package main

import (
	"strings"
	"testing"
)

func TestParseNftSet(t *testing.T) {
	out := `{"nftables":[{"metainfo":{"version":"1.0.9"}},{"set":{"family":"inet","name":"blocked","table":"mor_firewall","type":"ipv4_addr","elem":["163.172.205.61",{"elem":{"val":"218.92.0.56","comment":"SSH ATTACK"}}]}}]}`
	m, err := parseNftSet([]byte(out))
	if err != nil {
		t.Fatal(err)
	}
	if len(m) != 2 || m["163.172.205.61"] != "" || m["218.92.0.56"] != "SSH ATTACK" {
		t.Fatalf("got %v", m)
	}
	m, err = parseNftSet([]byte(`{"nftables":[{"set":{"name":"blocked"}}]}`))
	if err != nil || len(m) != 0 {
		t.Fatalf("empty set: %v %v", m, err)
	}
}

func TestNftComment(t *testing.T) {
	if got := nftComment("bad \"guy\"\\\n x"); got != "bad guy x" {
		t.Fatalf("got %q", got)
	}
	if len(nftComment(strings.Repeat("a", 300))) != 120 {
		t.Fatal("not cut")
	}
}

func TestTableScript(t *testing.T) {
	f := &firewall{sipPort: 5060, cps: 20}
	s := f.tableScript()
	for _, want := range []string{"udp dport 5060 @th,64,88 0x494e56495445207369703a", "limit rate over 20/second", "hook prerouting priority -150"} {
		if !strings.Contains(s, want) {
			t.Errorf("missing %q in\n%s", want, s)
		}
	}
}
