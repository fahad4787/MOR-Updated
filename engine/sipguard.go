package main

// SIP password guessing protection (new; the old server had none). Internet scanners try thousands
// of phone names and passwords to make free calls on someone else's account. Asterisk reports every
// failed attempt as a security event over AMI (unknown phone name, wrong password). When one IP
// address fails SIP_GUARD_LIMIT times (default 20) within SIP_GUARD_MINUTES (default 10), the engine
// adds it to Settings -> Blocked IPs with the reason "MOR-SIP-PASSWORD-GUESSING", and the firewall
// (firewall.go) drops it within 15 s. It stays blocked until the admin clicks Unblock, like every
// other blocked IP. Never blocked: IPs of phones with a fixed IP (the firewall allows those first),
// and addresses in SIP_GUARD_TRUST (default: private networks, so a phone in the office or Docker's
// own address can never be locked out). SIP_GUARD=off turns it off.

import (
	"bufio"
	"fmt"
	"net"
	"os"
	"strings"
	"time"
)

const sipGuardReason = "MOR-SIP-PASSWORD-GUESSING"

// Security events that mean "someone tried to log in and failed". ChallengeSent (normal first
// step of every login) and SuccessfulAuth are not counted.
var sipGuardEvents = map[string]bool{
	"InvalidAccountID":        true, // phone name does not exist
	"ChallengeResponseFailed": true, // wrong password
	"InvalidPassword":         true,
	"FailedACL":               true, // not allowed from this address (device permit/deny)
}

type sipGuard struct {
	limit  int
	window time.Duration
	trust  []*net.IPNet
	fails  map[string][]time.Time
	block  func(ip string, n int) error // writes the block row (replaced in tests)
	now    func() time.Time
}

func newSipGuard(block func(string, int) error) *sipGuard {
	g := &sipGuard{limit: 20, window: 10 * time.Minute, fails: map[string][]time.Time{},
		block: block, now: time.Now}
	fmt.Sscan(env("SIP_GUARD_LIMIT", "20"), &g.limit)
	var min int
	if _, err := fmt.Sscan(env("SIP_GUARD_MINUTES", "10"), &min); err == nil && min > 0 {
		g.window = time.Duration(min) * time.Minute
	}
	for _, c := range strings.Split(env("SIP_GUARD_TRUST", "127.0.0.0/8,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16"), ",") {
		if _, n, err := net.ParseCIDR(strings.TrimSpace(c)); err == nil {
			g.trust = append(g.trust, n)
		}
	}
	return g
}

// eventIP returns the caller's IPv4 address of a failed-login security event, else "".
// RemoteAddress looks like "IPV4/UDP/203.0.113.5/5060".
func eventIP(ev map[string]string) string {
	if !sipGuardEvents[ev["Event"]] {
		return ""
	}
	parts := strings.Split(ev["RemoteAddress"], "/")
	if len(parts) < 3 {
		return ""
	}
	if ip := net.ParseIP(parts[2]).To4(); ip != nil {
		return ip.String()
	}
	return ""
}

// failed counts one failure; returns true when the IP was blocked by this one.
func (g *sipGuard) failed(ip string) bool {
	p := net.ParseIP(ip)
	if p == nil {
		return false
	}
	for _, n := range g.trust {
		if n.Contains(p) {
			return false
		}
	}
	now := g.now()
	keep := g.fails[ip][:0]
	for _, t := range g.fails[ip] {
		if now.Sub(t) < g.window {
			keep = append(keep, t)
		}
	}
	keep = append(keep, now)
	g.fails[ip] = keep
	if len(keep) < g.limit {
		return false
	}
	if err := g.block(ip, len(keep)); err != nil {
		return false // try again on the next failure
	}
	delete(g.fails, ip) // count again from 0 (after an Unblock, a new block needs a new series)
	return true
}

// tidy forgets old counts so the map cannot grow without end.
func (g *sipGuard) tidy() {
	now := g.now()
	for ip, ts := range g.fails {
		if len(ts) == 0 || now.Sub(ts[len(ts)-1]) >= g.window {
			delete(g.fails, ip)
		}
	}
}

// blockRow adds the IP to Settings -> Blocked IPs (unblock = 2: "to block"), unless it is already
// listed there for this server. A device IP is skipped: the firewall would never block it anyway.
func (e *engine) sipGuardBlock(ip string, n int) error {
	var x int
	err := e.db.QueryRow(`SELECT COUNT(*) FROM blocked_ips WHERE server_id = ? AND blocked_ip = ? AND unblock IN (0, 2)`, e.serverID, ip).Scan(&x)
	if err != nil {
		return err
	}
	if x == 0 {
		if err = e.db.QueryRow(`SELECT COUNT(*) FROM devices WHERE host = ?`, ip).Scan(&x); err != nil {
			return err
		}
		if x > 0 {
			e.logf("sip guard: %s failed %d logins but is a phone's fixed IP, not blocked", ip, n)
			return nil
		}
		if _, err = e.db.Exec(`INSERT INTO blocked_ips (server_id, blocked_ip, chain, unblock) VALUES (?, ?, ?, 2)`, e.serverID, ip, sipGuardReason); err != nil {
			return err
		}
	}
	e.logf("sip guard: %s blocked after %d failed SIP logins", ip, n)
	return nil
}

// sipGuardLoop listens to Asterisk's security events over AMI for as long as the engine runs.
func (e *engine) sipGuardLoop() {
	host := os.Getenv("AMI_HOST")
	if host == "" || strings.EqualFold(os.Getenv("SIP_GUARD"), "off") {
		e.logf("sip guard: off")
		return
	}
	g := newSipGuard(e.sipGuardBlock)
	// Asterisk read the engine's AMI login before it allowed security events (older engine): reload it.
	_ = amiCommand("manager reload")
	e.logf("sip guard: block an IP after %d failed SIP logins within %s", g.limit, g.window)
	for {
		if err := e.sipGuardListen(host, g); err != nil {
			e.logf("sip guard: %v (again in 10 s)", err)
		}
		time.Sleep(10 * time.Second)
	}
}

func (e *engine) sipGuardListen(host string, g *sipGuard) error {
	conn, err := net.DialTimeout("tcp", host, 3*time.Second)
	if err != nil {
		return err
	}
	defer conn.Close()
	fmt.Fprintf(conn, "Action: Login\r\nUsername: %s\r\nSecret: %s\r\nEvents: security\r\n\r\n", env("AMI_USER", "mor-engine"), os.Getenv("AMI_SECRET"))
	// Asterisk sends nothing while all is quiet: a ping every minute shows a dead link.
	stop := make(chan struct{})
	defer close(stop)
	go func() {
		t := time.NewTicker(time.Minute)
		defer t.Stop()
		for {
			select {
			case <-stop:
				return
			case <-t.C:
				fmt.Fprintf(conn, "Action: Ping\r\n\r\n")
			}
		}
	}()
	r := bufio.NewReader(conn)
	ev := map[string]string{}
	lastTidy := time.Now()
	for {
		_ = conn.SetReadDeadline(time.Now().Add(150 * time.Second))
		line, err := r.ReadString('\n')
		if err != nil {
			return err
		}
		line = strings.TrimRight(line, "\r\n")
		if line != "" {
			if k, v, ok := strings.Cut(line, ": "); ok {
				ev[k] = v
			}
			continue
		}
		if strings.HasPrefix(ev["Message"], "Authentication failed") {
			return fmt.Errorf("AMI login failed")
		}
		if ip := eventIP(ev); ip != "" {
			g.failed(ip)
		}
		ev = map[string]string{}
		if time.Since(lastTidy) > time.Minute {
			g.tidy()
			lastTidy = time.Now()
		}
	}
}
