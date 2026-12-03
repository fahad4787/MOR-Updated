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

	"github.com/go-sql-driver/mysql"
)

type engine struct {
	db        *sql.DB
	serverID  int
	pjsipPath string
	pjsipSum  [32]byte

	stmtCaller   *sql.Stmt
	stmtLocRules *sql.Stmt
	stmtProvRule *sql.Stmt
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

	prep := func(q string) *sql.Stmt {
		if err != nil {
			return nil
		}
		var st *sql.Stmt
		st, err = db.Prepare(q)
		return st
	}
	e.stmtCaller = prep(`SELECT d.user_id, IFNULL(u.owner_id,0), IFNULL(d.location_id,1), IFNULL(u.lcr_id,0),
	        IFNULL(u.tariff_id,0), IFNULL(u.blocked,0)
	      FROM devices d LEFT JOIN users u ON u.id = d.user_id WHERE d.id = ?`)
	e.stmtLocRules = prep(`SELECT location_id, IFNULL(cut,''), IFNULL(` + "`add`" + `,''), IFNULL(lcr_id,0), IFNULL(tariff_id,0)
	      FROM locationrules
	      WHERE enabled = 1 AND lr_type = 'dst' AND location_id IN (?, 1)
	        AND ? BETWEEN minlen AND maxlen AND (device_id IS NULL OR device_id = 0 OR device_id = ?)`)
	e.stmtProvRule = prep(`SELECT IFNULL(cut,''), IFNULL(` + "`add`" + `,'') FROM providerrules
	      WHERE provider_id = ? AND enabled = 1 AND pr_type = 'dst' AND ? BETWEEN minlen AND maxlen
	      ORDER BY LENGTH(cut) DESC LIMIT 1`)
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
	host := os.Getenv("AMI_HOST")
	if host == "" {
		return nil
	}
	conn, err := net.DialTimeout("tcp", host, 3*time.Second)
	if err != nil {
		return err
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))
	fmt.Fprintf(conn, "Action: Login\r\nUsername: %s\r\nSecret: %s\r\nEvents: off\r\n\r\n", env("AMI_USER", "mor-engine"), os.Getenv("AMI_SECRET"))
	fmt.Fprintf(conn, "Action: Command\r\nCommand: %s\r\n\r\nAction: Logoff\r\n\r\n", cmd)
	r := bufio.NewReader(conn)
	for {
		line, err := r.ReadString('\n')
		if err != nil {
			return nil // AMI closes after Logoff
		}
		if strings.HasPrefix(line, "Message: Authentication failed") {
			return fmt.Errorf("AMI login failed")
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
		if err := e.writeManagerConf(); err != nil {
			log.Fatal(err)
		}
		_, n, err := e.syncPJSIP()
		if err != nil {
			log.Fatal(err)
		}
		log.Printf("wrote %s: %d devices", e.pjsipPath, n)
	case "serve":
		if err := e.writeManagerConf(); err != nil {
			log.Fatal(err)
		}
		go e.pjsipLoop()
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
		e.benchRoute(atoi64(os.Args[2]), os.Args[3], times)
	case "check-routes": // check-routes [n]: replay old answered calls, compare with the old engine's choice
		n := 2000
		if len(os.Args) > 2 {
			fmt.Sscan(os.Args[2], &n)
		}
		e.checkRoutes(n)
	default:
		log.Fatalf("unknown command %q (serve, gen-pjsip, bench-route, check-routes)", cmd)
	}
}

func (e *engine) benchRoute(deviceID int64, dst string, times int) {
	var all []time.Duration
	var d *decision
	var err error
	for i := 0; i < times; i++ {
		t := time.Now()
		if d, err = e.decide(deviceID, dst, time.Now().UTC()); err != nil {
			log.Fatal(err)
		}
		all = append(all, time.Since(t))
	}
	sort.Slice(all, func(i, j int) bool { return all[i] < all[j] })
	names := []string{}
	for _, r := range d.Routes {
		names = append(names, fmt.Sprintf("%s (%s, rate %.5f)", r.ProviderName, r.DialString, r.Rate))
	}
	fmt.Printf("device %d dials %s -> %s, lcr %d, refused %d %s\nproviders: %s\n", deviceID, dst, d.Localized, d.LcrID, d.FailCode, d.FailWhy, strings.Join(names, "; "))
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
		d, err := e.decide(r.dev, strings.TrimPrefix(r.dst, "+"), r.when)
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
