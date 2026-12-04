package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWriteNetworkConf(t *testing.T) {
	dir := t.TempDir()
	e := &engine{pjsipPath: filepath.Join(dir, "pjsip_mor.conf")}
	t.Setenv("SIP_BIND", "")
	t.Setenv("SIP_PUBLIC_ADDRESS", "203.0.113.7")
	t.Setenv("SIP_LOCAL_NETS", "10.0.0.0/8, 192.168.0.0/16")
	t.Setenv("RTP_PORTS", "")
	if err := e.writeNetworkConf(); err != nil {
		t.Fatal(err)
	}
	tr, _ := os.ReadFile(filepath.Join(dir, "pjsip_transport.conf"))
	for _, want := range []string{"bind = 0.0.0.0:5060", "local_net = 10.0.0.0/8", "local_net = 192.168.0.0/16",
		"external_media_address = 203.0.113.7", "external_signaling_address = 203.0.113.7"} {
		if !strings.Contains(string(tr), want) {
			t.Errorf("transport missing %q:\n%s", want, tr)
		}
	}
	rtp, _ := os.ReadFile(filepath.Join(dir, "rtp_mor.conf"))
	if !strings.Contains(string(rtp), "rtpstart = 10000\nrtpend = 20000") {
		t.Errorf("rtp: %s", rtp)
	}
	// no public address: no external_* lines (server has the public IP itself)
	t.Setenv("SIP_PUBLIC_ADDRESS", "")
	if err := e.writeNetworkConf(); err != nil {
		t.Fatal(err)
	}
	if tr, _ = os.ReadFile(filepath.Join(dir, "pjsip_transport.conf")); strings.Contains(string(tr), "external_") {
		t.Errorf("unexpected external address:\n%s", tr)
	}
	// bad values are refused, not written into Asterisk's config
	for k, v := range map[string]string{"SIP_LOCAL_NETS": "10.0.0.0", "SIP_PUBLIC_ADDRESS": "1.2.3.4\nbind=x", "RTP_PORTS": "20000", "SIP_BIND": "5060"} {
		t.Run(k, func(t *testing.T) {
			t.Setenv(k, v)
			if err := e.writeNetworkConf(); err == nil {
				t.Errorf("%s=%q accepted", k, v)
			}
		})
	}
}
