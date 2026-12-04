package main

// Firewall of the server, replacing four old cron scripts (source in
// reference/mor2nd/usr/src/mor/x14/helpers/mor_gui_iptables and .../mor_ip_whitelist):
//
//	mor_ip_whitelist.sh   (every 15 min) iptables chain MOR-IPAUTH-WHITELIST: IPs of devices with a
//	                      fixed host, and chain MOR-RATELIMIT: at most 20 SIP INVITEs per second per IP
//	mor_block_ip.sh       (every minute) blocks IPs added on Settings -> Blocked IPs (blocked_ips, unblock=2)
//	mor_unblock_ip.sh     (every minute) unblocks IPs the admin clicked "Unblock" for (unblock=1)
//	mor_get_blocked_ip.sh (every minute) writes what the firewall really blocks into blocked_ips
//	                      (unblock=0); the Blocked IPs page lists those rows
//
// The new server uses nftables (iptables is legacy on Ubuntu 24.04) in its own table
// "inet mor_firewall", so it never touches Docker's or the system's own rules. The chain hooks
// "prerouting" (before Docker forwards a published port to a container), so it works both when
// Asterisk listens on the host and when it runs in a container. Rule order is the old one:
//  1. SIP INVITE over 20 per second from one IP: rejected (applies to every IP, as before)
//  2. device IPs (whitelist): allowed, never blocked
//  3. blocked IPs: dropped
//
// It runs as "mor-engine firewall" in a container with network_mode: host and NET_ADMIN.
// FIREWALL_MODE: on (default) changes the firewall; dry only logs the nft commands and keeps the
// blocked_ips table as if it had; off does nothing.

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"regexp"
	"sort"
	"strings"
	"time"
)

const (
	fwTable   = "mor_firewall"
	fwGUIName = "MOR-BLOCKED-IP-FROM-GUI" // reason shown when none was given, as the old chain name
)

func firewallMode() string {
	switch m := strings.ToLower(os.Getenv("FIREWALL_MODE")); m {
	case "dry", "off":
		return m
	default:
		return "on"
	}
}

type firewall struct {
	e        *engine
	mode     string
	sipPort  int
	cps      int
	nft      func(script string) error         // applies an nft script (replaced in tests)
	listSet  func() (map[string]string, error) // IPs in the blocked set with their comment
	lastWL   string
	lastBL   string
	created  bool
	dryState map[string]string // dry mode: what would be blocked
}

func newFirewall(e *engine) *firewall {
	f := &firewall{e: e, mode: firewallMode(), sipPort: 5060, cps: 20}
	fmt.Sscan(env("SIP_PORT", "5060"), &f.sipPort)
	fmt.Sscan(env("FIREWALL_CPS_LIMIT", "20"), &f.cps)
	f.nft = runNft
	f.listSet = listBlockedSet
	return f
}

func runNft(script string) error {
	cmd := exec.Command("nft", "-f", "-")
	cmd.Stdin = strings.NewReader(script)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("nft: %v: %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}

// listBlockedSet reads the blocked set back from the kernel (like the old iptables-save parsing).
func listBlockedSet() (map[string]string, error) {
	out, err := exec.Command("nft", "-j", "list", "set", "inet", fwTable, "blocked").Output()
	if err != nil {
		return nil, fmt.Errorf("nft list set: %v", err)
	}
	return parseNftSet(out)
}

func parseNftSet(out []byte) (map[string]string, error) {
	var doc struct {
		Nftables []struct {
			Set *struct {
				Elem []json.RawMessage `json:"elem"`
			} `json:"set"`
		} `json:"nftables"`
	}
	if err := json.Unmarshal(out, &doc); err != nil {
		return nil, err
	}
	res := map[string]string{}
	for _, item := range doc.Nftables {
		if item.Set == nil {
			continue
		}
		for _, raw := range item.Set.Elem {
			var ip string
			if json.Unmarshal(raw, &ip) == nil { // plain element
				res[ip] = ""
				continue
			}
			var el struct {
				Elem struct {
					Val     string `json:"val"`
					Comment string `json:"comment"`
				} `json:"elem"`
			}
			if err := json.Unmarshal(raw, &el); err != nil {
				return nil, err
			}
			res[el.Elem.Val] = el.Elem.Comment
		}
	}
	return res, nil
}

// tableScript creates the table, sets and chain (once; "add" keeps an existing one as it is).
func (f *firewall) tableScript() string {
	return fmt.Sprintf(`add table inet %[1]s
add set inet %[1]s whitelist { type ipv4_addr; flags interval; auto-merge; }
add set inet %[1]s blocked { type ipv4_addr; }
add set inet %[1]s cps { type ipv4_addr; flags dynamic; timeout 1m; size 65536; }
add chain inet %[1]s prerouting { type filter hook prerouting priority -150; policy accept; }
flush chain inet %[1]s prerouting
add rule inet %[1]s prerouting udp dport %[2]d @th,64,88 0x%[3]x update @cps { ip saddr limit rate over %[4]d/second } counter reject comment "MOR-RATELIMIT"
add rule inet %[1]s prerouting ip saddr @whitelist counter return comment "MOR-IPAUTH-WHITELIST"
add rule inet %[1]s prerouting ip saddr @blocked counter drop comment "%[5]s"
`, fwTable, f.sipPort, []byte("INVITE sip:"), f.cps, fwGUIName)
}

var hostRange = regexp.MustCompile(`^(\d+\.\d+\.\d+)\.(\d+)-(\d+)$`)

// whitelist: device hosts, "a.b.c.d" or the old range form "a.b.c.d-e" (= a.b.c.d to a.b.c.e).
func (f *firewall) whitelist() ([]string, error) {
	rows, err := f.e.db.Query(`SELECT DISTINCT host FROM devices WHERE host NOT IN ('0.0.0.0','dynamic','127.0.0.1')`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []string
	for rows.Next() {
		var h sql.NullString
		if err := rows.Scan(&h); err != nil {
			return nil, err
		}
		host := strings.TrimSpace(h.String)
		if m := hostRange.FindStringSubmatch(host); m != nil {
			from, to := net.ParseIP(m[1]+"."+m[2]).To4(), net.ParseIP(m[1]+"."+m[3]).To4()
			if from != nil && to != nil && bytes.Compare(from, to) <= 0 {
				list = append(list, from.String()+"-"+to.String())
			}
		} else if ip := net.ParseIP(host).To4(); ip != nil {
			list = append(list, ip.String())
		}
	}
	sort.Strings(list)
	return list, rows.Err()
}

type blockRow struct {
	id     int64
	ip     string
	reason string
}

func (f *firewall) rows(unblock int) ([]blockRow, error) {
	rows, err := f.e.db.Query(`SELECT id, IFNULL(blocked_ip,''), IFNULL(chain,'') FROM blocked_ips WHERE server_id = ? AND unblock = ? ORDER BY id`, f.e.serverID, unblock)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var list []blockRow
	for rows.Next() {
		var r blockRow
		if err := rows.Scan(&r.id, &r.ip, &r.reason); err != nil {
			return nil, err
		}
		r.ip = strings.TrimSpace(r.ip)
		list = append(list, r)
	}
	return list, rows.Err()
}

// nftComment keeps a reason safe inside an nft quoted comment (max 128 bytes).
func nftComment(s string) string {
	s = strings.Map(func(r rune) rune {
		if r == '"' || r == '\\' || r < ' ' {
			return -1
		}
		return r
	}, s)
	if len(s) > 120 {
		s = s[:120]
	}
	return s
}

// sync does one round: unblock requests, block list, whitelist, then the rows for the web page.
func (f *firewall) sync() error {
	db := f.e.db
	// 1. Unblock requests (old mor_unblock_ip.sh): forget the IP's block rows of this server.
	unblock, err := f.rows(1)
	if err != nil {
		return err
	}
	for _, r := range unblock {
		if _, err := db.Exec(`DELETE FROM blocked_ips WHERE server_id = ? AND unblock = 2 AND blocked_ip = ?`, f.e.serverID, r.ip); err != nil {
			return err
		}
		if _, err := db.Exec(`DELETE FROM blocked_ips WHERE id = ?`, r.id); err != nil {
			return err
		}
		f.e.logf("firewall: unblock %s", r.ip)
	}

	// 2. What should be blocked (old mor_block_ip.sh) and allowed (old mor_ip_whitelist.sh).
	want, err := f.rows(2)
	if err != nil {
		return err
	}
	block := map[string]string{}
	for _, r := range want {
		if ip := net.ParseIP(r.ip).To4(); ip != nil {
			if _, dup := block[ip.String()]; !dup {
				block[ip.String()] = nftComment(r.reason)
			}
		} else {
			f.e.logf("firewall: not an IPv4 address, not blocked: %q (blocked_ips id %d)", r.ip, r.id)
		}
	}
	wl, err := f.whitelist()
	if err != nil {
		return err
	}
	ips := make([]string, 0, len(block))
	for ip := range block {
		ips = append(ips, ip)
	}
	sort.Strings(ips)
	var bl strings.Builder
	for _, ip := range ips {
		if block[ip] != "" {
			fmt.Fprintf(&bl, "%s comment \"%s\", ", ip, block[ip])
		} else {
			fmt.Fprintf(&bl, "%s, ", ip)
		}
	}
	wlText, blText := strings.Join(wl, ", "), strings.TrimSuffix(bl.String(), ", ")

	// 3. Apply in one nft transaction (all or nothing), only when something changed.
	if !f.created || wlText != f.lastWL || blText != f.lastBL {
		var s strings.Builder
		if !f.created {
			s.WriteString(f.tableScript())
		}
		fmt.Fprintf(&s, "flush set inet %s whitelist\n", fwTable)
		if wlText != "" {
			fmt.Fprintf(&s, "add element inet %s whitelist { %s }\n", fwTable, wlText)
		}
		fmt.Fprintf(&s, "flush set inet %s blocked\n", fwTable)
		if blText != "" {
			fmt.Fprintf(&s, "add element inet %s blocked { %s }\n", fwTable, blText)
		}
		switch f.mode {
		case "dry":
			f.e.logf("firewall (dry, not applied):\n%s", s.String())
			f.dryState = map[string]string{}
			for ip, c := range block {
				f.dryState[ip] = c
			}
		default:
			if err := f.nft(s.String()); err != nil {
				return err
			}
		}
		if !f.created || wlText != f.lastWL {
			f.e.logf("firewall: %d device IPs allowed, %d IPs blocked", len(wl), len(block))
		} else {
			f.e.logf("firewall: %d IPs blocked", len(block))
		}
		f.created, f.lastWL, f.lastBL = true, wlText, blText
	}

	// 4. Rows for the web page (old mor_get_blocked_ip.sh): what the firewall really blocks,
	//    leaving out device IPs (those are allowed first). Only changed rows are written, so the
	//    row ids the page links to ("Unblock") stay the same between rounds.
	var actual map[string]string
	if f.mode == "dry" {
		actual = f.dryState
	} else if actual, err = f.listSet(); err != nil {
		return err
	}
	allowed := func(ip string) bool {
		p := net.ParseIP(ip).To4()
		for _, w := range wl {
			from, to, ok := strings.Cut(w, "-")
			if !ok {
				to = from
			}
			if p != nil && bytes.Compare(p, net.ParseIP(from).To4()) >= 0 && bytes.Compare(p, net.ParseIP(to).To4()) <= 0 {
				return true
			}
		}
		return false
	}
	shown := map[string]string{}
	for ip, c := range actual {
		if allowed(ip) {
			continue
		}
		if c == "" {
			c = fwGUIName
		}
		shown[ip] = c
	}
	have, err := f.rows(0)
	if err != nil {
		return err
	}
	for _, r := range have {
		if c, ok := shown[r.ip]; ok && c == r.reason {
			delete(shown, r.ip) // already listed
			continue
		}
		if _, err := db.Exec(`DELETE FROM blocked_ips WHERE id = ? AND unblock = 0`, r.id); err != nil {
			return err
		}
	}
	for ip, c := range shown {
		if _, err := db.Exec(`INSERT INTO blocked_ips (server_id, blocked_ip, chain, unblock) VALUES (?, ?, ?, 0)`, f.e.serverID, ip, c); err != nil {
			return err
		}
	}
	return nil
}

// firewallLoop: one round every FIREWALL_PERIOD seconds (default 15; the old scripts ran every
// minute and the whitelist every 15 minutes). The device list is a small indexed query.
func (e *engine) firewallLoop() {
	f := newFirewall(e)
	if f.mode == "off" {
		e.logf("firewall: off (FIREWALL_MODE=off)")
		select {}
	}
	period := 15
	fmt.Sscan(env("FIREWALL_PERIOD", "15"), &period)
	e.logf("firewall: mode %s, server %d, SIP port %d, %d INVITEs/s per IP, every %ds", f.mode, e.serverID, f.sipPort, f.cps, period)
	for {
		start := time.Now()
		if err := f.sync(); err != nil {
			e.logf("firewall: %v", err)
			f.created = false // re-create and re-apply on the next round
		} else if d := time.Since(start); d > time.Second {
			e.logf("firewall: round took %s", d.Round(time.Millisecond))
		}
		time.Sleep(time.Duration(period) * time.Second)
	}
}
