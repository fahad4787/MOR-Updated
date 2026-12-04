package main

import (
	"reflect"
	"testing"
	"time"
)

// webJobsDue must follow the old cron lines: hourly at :00, daily at 00:00, monthly on the 1st at 00:10 (UTC).
func TestWebJobsDue(t *testing.T) {
	cases := []struct {
		at   string
		want []string
	}{
		{"2026-12-04 14:00", []string{"hourly_actions"}},
		{"2026-12-04 14:01", nil},
		{"2026-12-05 00:00", []string{"hourly_actions", "daily_actions"}},
		{"2027-01-01 00:00", []string{"hourly_actions", "daily_actions"}},
		{"2027-01-01 00:10", []string{"monthly_actions"}},
		{"2027-01-02 00:10", nil},
		{"2027-01-01 01:10", nil},
	}
	for _, c := range cases {
		at, _ := time.Parse("2006-01-02 15:04", c.at)
		if got := webJobsDue(at); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: got %v, want %v", c.at, got, c.want)
		}
	}
}
