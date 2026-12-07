// mor-engine: the new call engine for mor-next. Replaces the closed app_mor.so of the old server.
//
//	mor-engine serve       FastAGI server for the dial plan (route, cdr) + keeps PJSIP config in sync
//	mor-engine gen-pjsip   write the PJSIP config once and exit
//
// Settings come from environment variables (see compose.yaml).
package main

import (
	"bufio"
	"database/sql"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"sort"
	"strings"
	"time"

	"sync/atomic"

	"github.com/go-sql-driver/mysql"
)

type engine struct {
	db        *sql.DB
	serverID  int
	pjsipPath string
	pjsipSum  [32]byte
	pbx       pbxState

	stmtCaller     *sql.Stmt
	stmtLocRules   *sql.Stmt
	stmtProvRule   *sql.Stmt
	stmtUserActive *sql.Stmt
	stmtDevActive  *sql.Stmt
	stmtTariff     *sql.Stmt
	stmtDID        *sql.Stmt
	stmtDIDRates   *sql.Stmt
	stmtDIDActive  *sql.Stmt

	didNums    atomic.Pointer[map[string]struct{}]   // active DID numbers, refreshed by didLoop (nil: not loaded)
	lcrPeriods atomic.Pointer[map[int64][]lcrPeriod] // active LCR time periods by main LCR, refreshed by lcrPeriodLoop

	globalTimeout int // longest call in seconds (old mor.conf global_call_timeout)
}

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func (e *engine) logf(format string, a ...any) { log.Printf(format, a...) }

func openEngine() (*engine, error) {
	cfg := mysql.NewConfig()
	cfg.User = env("DB_USER", "mor")
	cfg.Passwd = os.Getenv("DB_PASSWORD")
	cfg.Net = "tcp"
	cfg.Addr = env("DB_HOST", "mysql") + ":" + env("DB_PORT", "3306")
	cfg.DBName = env("DB_NAME", "mor")
	cfg.Loc = time.UTC
	cfg.ParseTime = true
	cfg.Params = map[string]string{"time_zone": "'+00:00'"}
	db, err := sql.Open("mysql", cfg.FormatDSN())
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(64)
	db.SetMaxIdleConns(32)
	db.SetConnMaxLifetime(30 * time.Minute)
	for i := 0; ; i++ { // wait for MySQL on start-up
		if err = db.Ping(); err == nil || i == 30 {
			break
		}
		time.Sleep(2 * time.Second)
	}
	if err != nil {
		return nil, err
	}
	e := &engine{db: db, serverID: 1, pjsipPath: env("PJSIP_CONF", "/etc/asterisk/generated/pjsip_mor.conf")}
	fmt.Sscan(env("SERVER_ID", "1"), &e.serverID)
	e.globalTimeout = 7200
	fmt.Sscan(env("GLOBAL_CALL_TIMEOUT", "7200"), &e.globalTimeout)

	prep := func(q string) *sql.Stmt {
		if err != nil {
			return nil
		}
		var st *sql.Stmt
		st, err = db.Prepare(q)
		return st
	}
	e.stmtCaller = prep(`SELECT d.user_id, IFNULL(u.owner_id,0), IFNULL(d.location_id,1), IFNULL(u.lcr_id,0),
	        IFNULL(u.tariff_id,0), IFNULL(u.blocked,0),
	        IFNULL(u.balance,0), IFNULL(u.frozen_balance,0), IFNULL(u.credit,0), IFNULL(u.postpaid,0),
	        IFNULL(u.allow_loss_calls,0), IFNULL(u.call_limit,0), IFNULL(d.call_limit,0), IFNULL(d.max_timeout,0),
	        IFNULL(t.purpose,'')
	      FROM devices d LEFT JOIN users u ON u.id = d.user_id LEFT JOIN tariffs t ON t.id = u.tariff_id
	      WHERE d.id = ?`)
	// The user's own calls (count and cost so far), plus what calls to DIDs the user owns cost the
	// user so far (did_owner_rate, index dst_user_id_index).
	e.stmtUserActive = prep(`SELECT COUNT(*), IFNULL(SUM(IF(answer_time IS NULL, 0,
	        user_rate * GREATEST(TIMESTAMPDIFF(SECOND, answer_time, UTC_TIMESTAMP()), 0) / 60)), 0)
	        + (SELECT IFNULL(SUM(did_owner_rate * GREATEST(TIMESTAMPDIFF(SECOND, answer_time, UTC_TIMESTAMP()), 0) / 60), 0)
	           FROM activecalls WHERE dst_user_id = ? AND answer_time IS NOT NULL AND did_owner_rate > 0)
	      FROM activecalls WHERE user_id = ?`)
	e.stmtDevActive = prep(`SELECT COUNT(*) FROM activecalls WHERE src_device_id = ?`)
	e.stmtTariff = prep(`SELECT purpose FROM tariffs WHERE id = ?`)
	e.stmtLocRules = prep(`SELECT location_id, IFNULL(cut,''), IFNULL(` + "`add`" + `,''), IFNULL(lcr_id,0), IFNULL(tariff_id,0)
	      FROM locationrules
	      WHERE enabled = 1 AND lr_type = 'dst' AND location_id IN (?, 1)
	        AND ? BETWEEN minlen AND maxlen AND (device_id IS NULL OR device_id = 0 OR device_id = ?)`)
	e.stmtProvRule = prep(`SELECT IFNULL(cut,''), IFNULL(` + "`add`" + `,'') FROM providerrules
	      WHERE provider_id = ? AND enabled = 1 AND pr_type = 'dst' AND ? BETWEEN minlen AND maxlen
	      ORDER BY LENGTH(cut) DESC LIMIT 1`)
	e.stmtDID = prep(`SELECT d.id, d.did, IFNULL(d.status,''), IFNULL(d.user_id,0), IFNULL(d.device_id,0), IFNULL(d.dialplan_id,0),
	        IFNULL(d.provider_id,0), IFNULL(d.call_limit,0), IFNULL(u.blocked,0),
	        IFNULL(u.balance,0) - IFNULL(u.frozen_balance,0) + IF(IFNULL(u.postpaid,0) = 1, IFNULL(u.credit,0), 0),
	        IF(IFNULL(u.postpaid,0) = 1 AND u.credit = -1, 1, 0), IFNULL(cur.exchange_rate,1)
	      FROM dids d
	      LEFT JOIN users u ON u.id = d.user_id
	      LEFT JOIN tariffs t ON t.id = d.owner_tariff_id
	      LEFT JOIN currencies cur ON cur.name = t.currency
	      WHERE d.did = ?
	      ORDER BY d.status = 'active' DESC LIMIT 1`)
	e.stmtDIDRates = prep(`SELECT IFNULL(rate_type,''), IFNULL(rate,0), IFNULL(connection_fee,0), GREATEST(increment_s,1), min_time
	      FROM didrates
	      WHERE did_id = ? AND (daytype = '' OR daytype IS NULL OR daytype = ?) AND ? BETWEEN start_time AND end_time
	      ORDER BY (daytype = '' OR daytype IS NULL), id`)
	e.stmtDIDActive = prep(`SELECT COUNT(*) FROM activecalls WHERE did_id = ?`)
	return e, err
}

func (e *engine) serveConn(conn net.Conn) {
	defer conn.Close()
	s, err := newAGISession(conn)
	if err == io.EOF {
		return // health check: connect and close
	}
	if err != nil {
		e.logf("agi: %v", err)
		return
	}
	switch s.script() {
	case "route":
		err = e.handleRoute(s)
	case "cdr":
		err = e.handleCDR(s)
	case "answer":
		err = e.handleAnswer(s)
	case "localcdr":
		err = e.handleLocalCDR(s)
	case "acc2user":
		err = e.handleAcc2User(s)
	case "featurecode":
		err = e.handleFeatureCode(s)
	case "vmpass":
		err = e.handleVMPass(s)
	default:
		err = fmt.Errorf("unknown AGI script %q", s.script())
	}
	if err != nil {
		e.logf("agi %s %s: %v", s.script(), s.env["agi_uniqueid"], err)
		_ = s.set("MOR_ENGINE_ERROR", "1")
	}
}

// amiCommand runs one Asterisk CLI command over the manager interface (AMI).
func amiCommand(cmd string) error {
	_, err := amiCommandOutput(cmd)
	return err
}

// amiCommandOutput runs one Asterisk CLI command over AMI and returns its output lines.
// It returns an error unless Asterisk confirmed the command, so callers never act on a
// half-read answer. Without AMI_HOST (tests outside Docker) it does nothing.
func amiCommandOutput(cmd string) ([]string, error) {
	host := os.Getenv("AMI_HOST")
	if host == "" {
		return nil, nil
	}
	conn, err := net.DialTimeout("tcp", host, 3*time.Second)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	fmt.Fprintf(conn, "Action: Login\r\nUsername: %s\r\nSecret: %s\r\nEvents: off\r\n\r\n", env("AMI_USER", "mor-engine"), os.Getenv("AMI_SECRET"))
	fmt.Fprintf(conn, "Action: Command\r\nActionID: mor-cmd\r\nCommand: %s\r\n\r\nAction: Logoff\r\n\r\n", cmd)
	// The answer comes in blocks separated by empty lines; ours is the one with our ActionID.
	r := bufio.NewReader(conn)
	var block []string
	for {
		line, err := r.ReadString('\n')
		if err != nil {
			return nil, fmt.Errorf("AMI: no answer to %q", cmd) // closed before our block
		}
		line = strings.TrimRight(line, "\r\n")
		if line != "" {
			block = append(block, line)
			continue
		}
		var out []string
		mine, success := false, false
		for _, l := range block {
			switch {
			case strings.HasPrefix(l, "Message: Authentication failed"):
				return nil, fmt.Errorf("AMI login failed")
			case l == "ActionID: mor-cmd":
				mine = true
			case l == "Response: Success" || l == "Response: Follows":
				success = true
			case strings.HasPrefix(l, "Output: "):
				out = append(out, strings.TrimPrefix(l, "Output: "))
			}
		}
		block = block[:0]
		if mine {
			if !success {
				return nil, fmt.Errorf("AMI command %q failed", cmd)
			}
			return out, nil
		}
	}
}

func (e *engine) pjsipLoop() {
	for {
		changed, n, err := e.syncPJSIP()
		switch {
		case err != nil:
			e.logf("pjsip config: %v", err)
		case changed:
			e.logf("pjsip config written: %d devices", n)
			if err := amiCommand("module reload res_pjsip.so"); err != nil {
				e.logf("pjsip reload: %v", err)
				e.pjsipSum = [32]byte{} // try again next round
			}
		}
		e.syncPBX()
		time.Sleep(10 * time.Second)
	}
}

func main() {
	log.SetFlags(log.LstdFlags | log.Lmicroseconds | log.LUTC)
	cmd := "serve"
	if len(os.Args) > 1 {
		cmd = os.Args[1]
	}
	e, err := openEngine()
	if err != nil {
		log.Fatalf("database: %v", err)
	}
	switch cmd {
	case "gen-pjsip":
		if err := e.writeNetworkConf(); err != nil {
			log.Fatal(err)
		}
		if err := e.writeManagerConf(); err != nil {
			log.Fatal(err)
		}
		if err := e.writeVoicemailGeneral(); err != nil {
			log.Fatal(err)
		}
		_, n, err := e.syncPJSIP()
		if err != nil {
			log.Fatal(err)
		}
		log.Printf("wrote %s: %d devices", e.pjsipPath, n)
	case "firewall": // host firewall: device whitelist, INVITE rate limit, Blocked IPs page (firewall.go)
		e.firewallLoop()
	case "firewall-once": // one firewall round, then exit (FIREWALL_MODE=dry to only show the nft commands)
		if err := newFirewall(e).sync(); err != nil {
			log.Fatal(err)
		}
	case "serve":
		if err := e.writeNetworkConf(); err != nil {
			log.Fatal(err)
		}
		if err := e.writeManagerConf(); err != nil {
			log.Fatal(err)
		}
		if err := e.writeVoicemailGeneral(); err != nil {
			log.Fatal(err)
		}
		go e.pjsipLoop()
		go e.sipGuardLoop()
		e.loadDIDNumbers()
		go e.didLoop(3 * time.Second)
		go e.cleanupLoop(time.Minute)
		go e.lcrPeriodLoop(3 * time.Second)
		go e.activeCallsDataLoop()
		go e.deleteOldCallsLoop()
		go e.webJobsLoop()
		go e.archiveLoop()
		go e.tempTablesLoop()
		go e.peersLoop()
		log.Printf("archive old calls: %s (ARCHIVE_OLD_CALLS)", archiveMode())
		log.Printf("delete old calls: %s (OLD_CALLS_DELETE)", oldCallsMode())
		if u := os.Getenv("WEB_JOBS_URL"); u != "" {
			log.Printf("web jobs (hourly, daily, monthly actions): %s", u)
		} else {
			log.Printf("web jobs: off (WEB_JOBS_URL empty)")
		}
		period := 1.0
		fmt.Sscan(env("BALANCE_CHECK_PERIOD", "1"), &period)
		if period > 0 {
			go e.balanceLoop(time.Duration(period * float64(time.Second)))
		}
		addr := env("AGI_LISTEN", ":4573")
		ln, err := net.Listen("tcp", addr)
		if err != nil {
			log.Fatal(err)
		}
		log.Printf("mor-engine listening for FastAGI on %s", addr)
		for {
			conn, err := ln.Accept()
			if err != nil {
				log.Printf("accept: %v", err)
				continue
			}
			go e.serveConn(conn)
		}
	case "bench-route": // bench-route <device_id> <number> [times]: time the routing decision, no call made
		if len(os.Args) < 4 {
			log.Fatal("usage: mor-engine bench-route <device_id> <number> [times]")
		}
		times := 200
		if len(os.Args) > 4 {
			fmt.Sscan(os.Args[4], &times)
		}
		e.loadDIDNumbers() // as in a live engine
		e.benchRoute(atoi64(os.Args[2]), os.Args[3], times)
	case "loadstats": // server load stats every 10 s (hoststats service; needs the host's /proc)
		e.loadStatsLoop()
	case "archive-once": // archive-once [on|dry]: move old calls to calls_old now (nightly in serve)
		mode := "dry"
		if len(os.Args) > 2 {
			mode = os.Args[2]
		}
		s, err := e.archiveSettings()
		if err != nil {
			log.Fatal(err)
		}
		n, err := e.archiveOldCalls(mode, s, mode == "on")
		if err != nil {
			log.Fatal(err)
		}
		fmt.Printf("%d calls handled (%s)\n", n, mode)
	case "drop-temp-tables": // drop leftover import_..._N tables older than a day (daily 04:30 in serve)
		n, err := e.dropTempTables()
		if err != nil {
			log.Fatal(err)
		}
		fmt.Printf("dropped %d tables\n", n)
	case "peers": // update device registration status and Asterisk version/uptime once (every minute in serve)
		if err := e.updatePeers(); err != nil {
			log.Fatal(err)
		}
		if err := e.updateServerInfo(); err != nil {
			log.Fatal(err)
		}
	case "check-routes": // check-routes [n]: replay old answered calls, compare with the old engine's choice
		n := 2000
		if len(os.Args) > 2 {
			fmt.Sscan(os.Args[2], &n)
		}
		e.checkRoutes(n)
	case "check-billing": // check-billing [n]: recompute old answered calls' billing, compare with stored values
		n := 2000
		if len(os.Args) > 2 {
			fmt.Sscan(os.Args[2], &n)
		}
		e.checkBilling(n)
	case "check-billing-all": // check-billing-all [workers]: price every old answered call again, save differences
		w := 8
		if len(os.Args) > 2 {
			fmt.Sscan(os.Args[2], &w)
		}
		e.checkBillingAll(w)
	case "cleanup": // remove active calls that Asterisk no longer has (also runs every minute in serve)
		n, err := e.cleanupActive()
		if err != nil {
			log.Fatal(err)
		}
		fmt.Printf("removed %d stale active calls\n", n)
	case "check-did": // check-did [n]: replay old answered DID calls, compare DID prices with stored values
		n := 5000
		if len(os.Args) > 2 {
			fmt.Sscan(os.Args[2], &n)
		}
		e.checkDID(n)
	case "active-calls-data": // write one active calls count (also runs every minute in serve)
		if err := e.activeCallsData(); err != nil {
			log.Fatal(err)
		}
	case "delete-old-calls": // delete-old-calls [on|dry]: delete or count old not answered calls (hourly in serve)
		mode := "dry"
		if len(os.Args) > 2 {
			mode = os.Args[2]
		}
		start := time.Now()
		cutoff, n, err := e.deleteOldCalls(mode, time.Time{})
		if err != nil {
			log.Fatal(err)
		}
		fmt.Printf("%s: %d not answered calls older than %s (%v)\n", mode, n, cutoff.Format("2006-01-02 15:04"), time.Since(start).Round(time.Millisecond))
	default:
		log.Fatalf("unknown command %q (serve, gen-pjsip, bench-route, check-routes, check-billing, check-billing-all, check-did, cleanup, active-calls-data, delete-old-calls, archive-once, drop-temp-tables, peers, loadstats, firewall, firewall-once)", cmd)
	}
}

func (e *engine) benchRoute(deviceID int64, dst string, times int) {
	var all []time.Duration
	var d *decision
	var err error
	for i := 0; i < times; i++ {
		t := time.Now()
		if d, err = e.decide(deviceID, dst, time.Now().UTC(), false); err != nil {
			log.Fatal(err)
		}
		all = append(all, time.Since(t))
	}
	sort.Slice(all, func(i, j int) bool { return all[i] < all[j] })
	names := []string{}
	for _, r := range d.Routes {
		names = append(names, fmt.Sprintf("%s (%s, rate %.5f)", r.ProviderName, r.DialString, r.Rate))
	}
	urate := "none"
	if d.UserRate != nil {
		urate = fmt.Sprintf("%.5f (prefix %s, increment %d s, minimum %d s)", d.UserRate.RateDefault(), d.UserRate.Prefix, d.UserRate.Inc, d.UserRate.Min)
	}
	fmt.Printf("device %d dials %s -> %s, lcr %d, refused %d %s\nuser rate: %s, call time limit %d s\nproviders: %s\n",
		deviceID, dst, d.Localized, d.LcrID, d.FailCode, d.FailWhy, urate, d.Timeout, strings.Join(names, "; "))
	fmt.Printf("%d runs: first %s, median %s, p95 %s, max %s\n", times, all[0], all[len(all)/2], all[len(all)*95/100], all[len(all)-1])
}

// checkRoutes replays the last n answered calls of the old system through decide() and compares
// the localised number and provider with what the old engine chose. Prints totals only (no numbers).
func (e *engine) checkRoutes(n int) {
	rows, err := e.db.Query(`SELECT src_device_id, dst, IFNULL(localized_dst,''), provider_id, calldate FROM calls
	      WHERE disposition = 'ANSWERED' AND provider_id > 0 AND src_device_id < 900000 AND dst <> ''
	      ORDER BY id DESC LIMIT ?`, n)
	if err != nil {
		log.Fatal(err)
	}
	type rec struct {
		dev      int64
		dst, loc string
		prov     int64
		when     time.Time
	}
	var recs []rec
	for rows.Next() {
		var r rec
		if err := rows.Scan(&r.dev, &r.dst, &r.loc, &r.prov, &r.when); err != nil {
			log.Fatal(err)
		}
		recs = append(recs, r)
	}
	rows.Close()
	var total, locOK, provFirst, provListed, refused int
	var times []time.Duration
	misses := map[string]int{}
	for _, r := range recs {
		total++
		t := time.Now()
		d, err := e.decide(r.dev, strings.TrimPrefix(r.dst, "+"), r.when, true)
		times = append(times, time.Since(t))
		if err != nil {
			log.Fatal(err)
		}
		if d.FailCode != 0 {
			refused++
			misses[fmt.Sprintf("refused %d", d.FailCode)]++
			continue
		}
		if r.loc == "" || d.Localized == r.loc {
			locOK++
		} else {
			misses["different localised number"]++
		}
		listed := false
		for i, rt := range d.Routes {
			if rt.ProviderID == r.prov {
				listed = true
				if i == 0 {
					provFirst++
				}
			}
		}
		if listed {
			provListed++
		} else {
			misses[fmt.Sprintf("old provider %d not in new list (lcr %d, %d routes)", r.prov, d.LcrID, len(d.Routes))]++
		}
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	fmt.Printf("%d old answered calls replayed\n  localised number same: %d\n  old provider is new first choice: %d\n  old provider in new list: %d\n  refused: %d\n",
		total, locOK, provFirst, provListed, refused)
	if len(times) > 0 {
		fmt.Printf("  decision time: median %s, p95 %s, max %s\n", times[len(times)/2], times[len(times)*95/100], times[len(times)-1])
	}
	for k, v := range misses {
		fmt.Printf("  miss: %s x%d\n", k, v)
	}
}
