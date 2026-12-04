package main

// Two small periodic jobs that the old server ran from cron as separate C programs
// (/usr/local/mor/mor_active_calls_data and mor_delete_old_calls, source in
// reference/mor2nd/usr/src/mor/x14/scripts). They run here, outside the call path.

import (
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
)

// activeCallsDataLoop: every minute (on the minute, like "*/1 * * * *") write the number of
// active calls into active_calls_data (graph on the Active calls page) and keep 2 days.
func (e *engine) activeCallsDataLoop() {
	for {
		now := time.Now()
		time.Sleep(now.Truncate(time.Minute).Add(time.Minute + 500*time.Millisecond).Sub(now)) // just after the minute, like cron
		if err := e.activeCallsData(); err != nil {
			e.logf("active calls data: %v", err)
		}
	}
}

func (e *engine) activeCallsData() error {
	var n int
	if err := e.db.QueryRow("SELECT COUNT(*) FROM activecalls").Scan(&n); err != nil {
		return err
	}
	if _, err := e.db.Exec("INSERT INTO active_calls_data(time, count) VALUES(NOW(), ?)", n); err != nil {
		return err
	}
	_, err := e.db.Exec("DELETE FROM active_calls_data WHERE time < DATE_SUB(NOW(), INTERVAL 2 DAY)")
	return err
}

// oldCallsMode reads OLD_CALLS_DELETE: "on" (default, as the old server) deletes, "dry" only
// counts and logs, "off" does nothing.
func oldCallsMode() string {
	switch m := strings.ToLower(os.Getenv("OLD_CALLS_DELETE")); m {
	case "dry", "off":
		return m
	default:
		return "on"
	}
}

// deleteOldCallsLoop: hourly at minute 30 (old cron "30 * * * *").
func (e *engine) deleteOldCallsLoop() {
	var since time.Time // zero: first run looks at all old calls, later runs only at the last day
	for {
		now := time.Now().UTC()
		next := now.Truncate(time.Hour).Add(30 * time.Minute)
		if !next.After(now) {
			next = next.Add(time.Hour)
		}
		time.Sleep(next.Sub(now))
		cutoff, n, err := e.deleteOldCalls(oldCallsMode(), since)
		if err != nil {
			e.logf("delete old calls: %v", err)
			continue
		}
		if !cutoff.IsZero() {
			since = cutoff.Add(-24 * time.Hour)
		}
		if n > 0 {
			e.logf("delete old calls (%s): %d not answered calls older than %s", oldCallsMode(), n, cutoff.Format("2006-01-02 15:04"))
		}
	}
}

// deleteOldCalls removes not answered calls (and their call_details) older than the setting
// Delete_not_Archived_not_Answered_Calls_older_than (days; 0 = keep all), in batches of 1,000
// like the old program. The cut-off is the current hour's :30 minus the days, as before.
// since (if not zero) limits the search to calls on or after it, so hourly runs read about one
// day of the calldate index instead of all old calls. Returns the cut-off and the number of calls.
func (e *engine) deleteOldCalls(mode string, since time.Time) (time.Time, int, error) {
	if mode == "off" {
		return time.Time{}, 0, nil
	}
	var v string
	err := e.db.QueryRow("SELECT IFNULL(value,'') FROM conflines WHERE name = 'Delete_not_Archived_not_Answered_Calls_older_than' LIMIT 1").Scan(&v)
	if err != nil && !strings.Contains(err.Error(), "no rows") {
		return time.Time{}, 0, err
	}
	days, _ := strconv.Atoi(strings.TrimSpace(v))
	if days <= 0 {
		return time.Time{}, 0, nil
	}
	now := time.Now().UTC()
	// Old: DATE_SUB(DATE_FORMAT(NOW(), '%Y-%m-%d %H:30:00'), INTERVAL days DAY), i.e. this hour's :30.
	cutoff := now.Truncate(time.Hour).Add(30*time.Minute).AddDate(0, 0, -days)
	where := "calldate < ? AND disposition != 'ANSWERED'"
	args := []any{cutoff}
	if !since.IsZero() {
		where = "calldate >= ? AND " + where
		args = append([]any{since}, args...)
	}
	if mode == "dry" {
		var n int
		err := e.db.QueryRow("SELECT COUNT(*) FROM calls WHERE "+where, args...).Scan(&n)
		return cutoff, n, err
	}
	total := 0
	// Each batch continues from the newest calldate of the previous one (rows before it are
	// already deleted), so a large backlog does not re-read all older answered calls every time.
	from := since
	for round := 0; round < 10000; round++ { // same loop guard as the old program
		w, a := where, args
		if !from.IsZero() {
			w, a = "calldate >= ? AND calldate < ? AND disposition != 'ANSWERED'", []any{from, cutoff}
		}
		rows, err := e.db.Query("SELECT id, calldate FROM calls WHERE "+w+" ORDER BY calldate LIMIT 1000", a...)
		if err != nil {
			return cutoff, total, err
		}
		var ids []string
		for rows.Next() {
			var id int64
			var cd time.Time
			if err := rows.Scan(&id, &cd); err != nil {
				rows.Close()
				return cutoff, total, err
			}
			ids = append(ids, strconv.FormatInt(id, 10))
			from = cd
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return cutoff, total, err
		}
		if len(ids) == 0 {
			return cutoff, total, nil
		}
		for i := 0; i < len(ids); i += 250 { // old BATCH_SIZE
			j := min(i+250, len(ids))
			list := strings.Join(ids[i:j], ",")
			if _, err := e.db.Exec("DELETE FROM call_details WHERE call_id IN (" + list + ")"); err != nil {
				return cutoff, total, err
			}
			res, err := e.db.Exec("DELETE FROM calls WHERE id IN (" + list + ")")
			if err != nil {
				return cutoff, total, err
			}
			k, _ := res.RowsAffected()
			if int(k) != j-i {
				return cutoff, total + int(k), fmt.Errorf("tried to delete %d calls, %d were deleted", j-i, k)
			}
			total += int(k)
		}
	}
	e.logf("delete old calls: possible loop, stopped after 10000 rounds")
	return cutoff, total, nil
}

// webJobsLoop replaces the old cron lines that called the web app with wget:
//
//	0 * * * *   callc/hourly_actions   (balance warnings, auto backup, cron actions, ...)
//	0 0 * * *   callc/daily_actions    (block users, daily subscriptions, ...)
//	10 0 1 * *  callc/monthly_actions  (monthly subscriptions)
//
// WEB_JOBS_URL is the web app's address (e.g. http://web:3000); empty turns this off. The web app
// keeps its own safety checks (cooldown time per job, Heartbeat IP), as before.
func (e *engine) webJobsLoop() {
	base := strings.TrimRight(os.Getenv("WEB_JOBS_URL"), "/")
	if base == "" {
		return
	}
	for {
		now := time.Now().UTC()
		next := now.Truncate(time.Minute).Add(time.Minute)
		time.Sleep(next.Sub(now) + 2*time.Second) // a little after the minute, like cron
		for _, job := range webJobsDue(next) {
			go e.runWebJob(base, job)
		}
	}
}

// webJobsDue lists the web jobs whose cron time is the minute t (UTC).
func webJobsDue(t time.Time) []string {
	var jobs []string
	if t.Minute() == 0 {
		jobs = append(jobs, "hourly_actions")
		if t.Hour() == 0 {
			jobs = append(jobs, "daily_actions")
		}
	}
	if t.Day() == 1 && t.Hour() == 0 && t.Minute() == 10 {
		jobs = append(jobs, "monthly_actions")
	}
	return jobs
}

var webJobClient = &http.Client{Timeout: 3 * time.Hour} // auto backup or subscriptions can take long

func (e *engine) runWebJob(base, job string) {
	start := time.Now()
	resp, err := webJobClient.Get(base + "/callc/" + job)
	if err != nil {
		e.logf("web job %s: %v", job, err)
		return
	}
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 200))
	resp.Body.Close()
	e.logf("web job %s: HTTP %d in %s %s", job, resp.StatusCode, time.Since(start).Round(time.Millisecond), strings.TrimSpace(string(body)))
}
