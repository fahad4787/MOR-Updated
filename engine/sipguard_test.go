package main

import (
	"testing"
	"time"
)

func TestEventIP(t *testing.T) {
	cases := []struct {
		ev   map[string]string
		want string
	}{
		{map[string]string{"Event": "InvalidAccountID", "RemoteAddress": "IPV4/UDP/203.0.113.5/5060"}, "203.0.113.5"},
		{map[string]string{"Event": "ChallengeResponseFailed", "RemoteAddress": "IPV4/TCP/198.51.100.7/40000"}, "198.51.100.7"},
		{map[string]string{"Event": "ChallengeSent", "RemoteAddress": "IPV4/UDP/203.0.113.5/5060"}, ""},
		{map[string]string{"Event": "SuccessfulAuth", "RemoteAddress": "IPV4/UDP/203.0.113.5/5060"}, ""},
		{map[string]string{"Event": "InvalidAccountID", "RemoteAddress": "bad"}, ""},
	}
	for _, c := range cases {
		if got := eventIP(c.ev); got != c.want {
			t.Errorf("%v: got %q want %q", c.ev, got, c.want)
		}
	}
}

func TestSipGuard(t *testing.T) {
	var blocked []string
	g := newSipGuard(func(ip string, n int) error { blocked = append(blocked, ip); return nil })
	now := time.Date(2026, 12, 7, 12, 0, 0, 0, time.UTC)
	g.now = func() time.Time { return now }

	// Private address: never blocked.
	for i := 0; i < 100; i++ {
		g.failed("192.168.1.10")
	}
	// Slow failures (a phone with an old password retrying every minute): at most 18 in the window, not blocked.
	for i := 0; i < 40; i++ {
		g.failed("203.0.113.9")
		now = now.Add(35 * time.Second)
	}
	if len(blocked) != 0 {
		t.Fatalf("blocked too early: %v", blocked)
	}
	// Scanner: 20 quick failures -> blocked once.
	for i := 0; i < 20; i++ {
		g.failed("198.51.100.7")
	}
	if len(blocked) != 1 || blocked[0] != "198.51.100.7" {
		t.Fatalf("scanner not blocked: %v", blocked)
	}
	g.failed("198.51.100.7")
	if len(blocked) != 1 {
		t.Fatalf("blocked twice: %v", blocked)
	}
	now = now.Add(time.Hour)
	g.tidy()
	if len(g.fails) != 0 {
		t.Fatalf("old counts kept: %v", g.fails)
	}
}
