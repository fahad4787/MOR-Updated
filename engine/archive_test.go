package main

import (
	"testing"
	"time"
)

func TestArchiveDue(t *testing.T) {
	s := archiveSettings{olderThan: 365, at: "02:00", till: "06:00"}
	day := func(h, m int) time.Time { return time.Date(2026, 12, 4, h, m, 0, 0, time.UTC) }
	for _, c := range []struct {
		now  time.Time
		want bool
	}{
		{day(1, 59), false}, {day(2, 0), true}, {day(2, 4), true}, {day(2, 5), false}, {day(14, 0), false},
	} {
		if got := archiveDue(c.now, s); got != c.want {
			t.Errorf("archiveDue(%s) = %v, want %v", c.now.Format("15:04"), got, c.want)
		}
	}
	if archiveDue(day(2, 1), archiveSettings{olderThan: 0, at: "02:00"}) {
		t.Error("archive with 0 days must be off")
	}
	if archiveDue(day(2, 1), archiveSettings{olderThan: 365, at: ""}) {
		t.Error("archive without Archive at must be off")
	}
	if got := archiveStopAt(day(2, 0), "06:00"); !got.Equal(day(6, 0)) {
		t.Errorf("stop = %s", got)
	}
	if got := archiveStopAt(day(23, 0), "01:00"); !got.Equal(day(1, 0).AddDate(0, 0, 1)) {
		t.Errorf("stop past midnight = %s", got)
	}
	if !archiveStopAt(day(2, 0), "").IsZero() {
		t.Error("empty Archive till must not stop")
	}
}

func TestParseContacts(t *testing.T) {
	lines := []string{
		"  Contact:  <Aor/ContactUri..............................> <Hash....> <Status> <RTT(ms)..>",
		"  Contact:  ipauthTestDev1/sip:203.0.113.10:60038        88e9e79b17 NonQual         nan",
		"  Contact:  prov_11/sip:203.0.113.20:5060                 e445e29beb Unavail         nan",
		"  Contact:  1001/sip:1001@10.0.0.5:5060                    aaaaaaaaaa Avail        12.6",
		"  Contact:  1001/sip:1001@10.0.0.6:5060                    bbbbbbbbbb Unavail         nan",
		"  Contact:  1002/sip:1002@10.0.0.7:5060                    cccccccccc Unknown         nan",
	}
	got := parseContacts(lines)
	want := map[string]string{"ipauthTestDev1": "Unmonitored", "prov_11": "UNREACHABLE", "1001": "OK (13 ms)", "1002": "UNKNOWN"}
	if len(got) != len(want) {
		t.Fatalf("got %v", got)
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s = %q, want %q", k, got[k], v)
		}
	}
}

func TestDiffSnaps(t *testing.T) {
	t0 := time.Now()
	a := procSnap{at: t0, cpuBusy: 100, cpuTotal: 1000,
		procs: map[int]procTick{1: {"mysql", 100}, 2: {"ruby", 50}, 3: {"ruby", 10}},
		disk:  map[string]uint64{"vda": 1000}}
	b := procSnap{at: t0.Add(10 * time.Second), cpuBusy: 300, cpuTotal: 2000,
		procs: map[int]procTick{1: {"mysql", 600}, 2: {"ruby", 150}, 3: {"ruby", 310}, 4: {"asterisk", 999}},
		disk:  map[string]uint64{"vda": 3000}}
	s := diffSnaps(a, b, 1.5)
	if s.cpu != 20 || s.mysql != 50 || s.ruby != 30 || s.asterisk != 0 || s.hdd != 20 || s.load1 != 1.5 {
		t.Errorf("got %+v", s)
	}
	if overLimit(s, loadLimits{hdd: 80}, true, true) != "" || overLimit(s, loadLimits{hdd: 10}, true, true) != "hdd" {
		t.Error("hdd limit")
	}
	if overLimit(s, loadLimits{mysql: 40}, true, false) != "" || overLimit(s, loadLimits{mysql: 40}, true, true) != "mysql" {
		t.Error("mysql limit only for DB")
	}
}
