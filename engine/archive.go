package main

// Nightly call archive and temporary table cleanup, as on the old server:
//
//   - mor_background_tasks (cron every minute) started /usr/local/mor/mor_archive_old_calls in the
//     5 minutes after Settings -> Calls "Archive at" (02:00). It made a task (task_id 2) on the
//     Background tasks page and moved calls older than "Move to old calls older than" (365 days)
//     from calls to calls_old, and their call_details to call_details_old, until "Archive till"
//     (06:00). Source: reference/mor2nd/usr/src/mor/x15/scripts/mor_archive_old_calls.c.
//   - check_temporary_tables.sh (cron 04:30) dropped import_..._<number> tables (left over by
//     CSV imports) older than one day.
//
// The other parts of mor_background_tasks (CDR rerate, CDR export, CDR compare, invoices) were
// never used on the old server; their pages say "not available" (docs/JOBS.md).

import (
	"fmt"
	"os"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// archiveMode reads ARCHIVE_OLD_CALLS: "on" (default, as the old server), "dry" (only count and
// log), "off".
func archiveMode() string {
	switch m := strings.ToLower(os.Getenv("ARCHIVE_OLD_CALLS")); m {
	case "dry", "off":
		return m
	default:
		return "on"
	}
}

type archiveSettings struct {
	olderThan     int    // Move_to_old_calls_older_than (days, 0 = off)
	at, till      string // Archive_at, Archive_till ("HH:MM", till may be empty)
	onlyAnswered  bool   // Archive_only_answered_calls: other calls are deleted, not archived
	deleteInstead bool   // Delete_Calls_instead_of_Archiving
	deleteOlder   int    // Delete_Archived_Calls_older_than (days, 0 = keep)
}

func (e *engine) archiveSettings() (archiveSettings, error) {
	var s archiveSettings
	rows, err := e.db.Query(`SELECT name, IFNULL(value,'') FROM conflines WHERE owner_id = 0 AND name IN
	  ('Move_to_old_calls_older_than','Archive_at','Archive_till','Archive_only_answered_calls',
	   'Delete_Calls_instead_of_Archiving','Delete_Archived_Calls_older_than')`)
	if err != nil {
		return s, err
	}
	defer rows.Close()
	for rows.Next() {
		var name, v string
		if err := rows.Scan(&name, &v); err != nil {
			return s, err
		}
		v = strings.TrimSpace(v)
		n, _ := strconv.Atoi(v)
		switch name {
		case "Move_to_old_calls_older_than":
			s.olderThan = n
		case "Archive_at":
			s.at = v
		case "Archive_till":
			s.till = v
		case "Archive_only_answered_calls":
			s.onlyAnswered = n == 1
		case "Delete_Calls_instead_of_Archiving":
			s.deleteInstead = n == 1
		case "Delete_Archived_Calls_older_than":
			s.deleteOlder = n
		}
	}
	return s, rows.Err()
}

var hhmmRe = regexp.MustCompile(`^([01]?\d|2[0-3]):([0-5]\d)$`)

// clockOn returns the time "HH:MM" on the day of t (UTC), or false when hhmm is not a time.
func clockOn(t time.Time, hhmm string) (time.Time, bool) {
	m := hhmmRe.FindStringSubmatch(hhmm)
	if m == nil {
		return time.Time{}, false
	}
	h, _ := strconv.Atoi(m[1])
	mi, _ := strconv.Atoi(m[2])
	y, mo, d := t.Date()
	return time.Date(y, mo, d, h, mi, 0, 0, time.UTC), true
}

// archiveDue: the old dispatcher only started the archive between Archive_at and Archive_at + 5 min.
func archiveDue(now time.Time, s archiveSettings) bool {
	at, ok := clockOn(now, s.at)
	return ok && s.olderThan > 0 && !now.Before(at) && now.Before(at.Add(5*time.Minute))
}

// archiveStopAt: the next Archive_till after start (zero when not set).
func archiveStopAt(start time.Time, till string) time.Time {
	t, ok := clockOn(start, till)
	if !ok {
		return time.Time{}
	}
	if !t.After(start) {
		t = t.AddDate(0, 0, 1)
	}
	return t
}

// archiveLoop checks every minute, like the old cron line, and runs the archive when it is due.
func (e *engine) archiveLoop() {
	for {
		now := time.Now()
		time.Sleep(now.Truncate(time.Minute).Add(time.Minute + 1500*time.Millisecond).Sub(now))
		if archiveMode() == "off" {
			continue
		}
		s, err := e.archiveSettings()
		if err != nil {
			e.logf("archive old calls: %v", err)
			continue
		}
		if !archiveDue(time.Now().UTC(), s) {
			continue
		}
		var recent int // the old program: no new task while one runs or within 5 minutes of the last
		if err := e.db.QueryRow(`SELECT COUNT(*) FROM background_tasks WHERE task_id = 2 AND
		    (created_at > DATE_SUB(NOW(), INTERVAL 5 MINUTE) OR (status = 'IN PROGRESS' AND created_at > DATE_SUB(NOW(), INTERVAL 1 HOUR)))`).Scan(&recent); err != nil {
			e.logf("archive old calls: %v", err)
			continue
		}
		if recent > 0 {
			continue
		}
		if _, err := e.archiveOldCalls(archiveMode(), s, true); err != nil {
			e.logf("archive old calls: %v", err)
		}
	}
}

// commonColumns lists the columns that both tables have (old program: same query on
// information_schema), so a column added to one table later does not break the archive.
func (e *engine) commonColumns(from, to string) (string, error) {
	rows, err := e.db.Query(`SELECT a.column_name FROM information_schema.columns a
	    JOIN information_schema.columns b ON b.table_schema = a.table_schema AND b.table_name = ? AND b.column_name = a.column_name
	    WHERE a.table_schema = DATABASE() AND a.table_name = ? ORDER BY a.ordinal_position`, to, from)
	if err != nil {
		return "", err
	}
	defer rows.Close()
	var cols []string
	for rows.Next() {
		var c string
		if err := rows.Scan(&c); err != nil {
			return "", err
		}
		cols = append(cols, "`"+c+"`")
	}
	if err := rows.Err(); err != nil {
		return "", err
	}
	if len(cols) == 0 {
		return "", fmt.Errorf("tables %s and %s have no common columns", from, to)
	}
	// Columns only in the live table would be lost (the old calls_old lacked 5; migration 005).
	var missing string
	if err := e.db.QueryRow(`SELECT IFNULL(GROUP_CONCAT(column_name), '') FROM information_schema.columns
	    WHERE table_schema = DATABASE() AND table_name = ? AND column_name NOT IN
	      (SELECT column_name FROM information_schema.columns WHERE table_schema = DATABASE() AND table_name = ?)`, from, to).Scan(&missing); err != nil {
		return "", err
	}
	if missing != "" {
		e.logf("archive old calls: WARNING %s has columns that %s lacks, their values are not kept: %s", from, to, missing)
	}
	return strings.Join(cols, ","), nil
}

// archiveOldCalls moves (or deletes, per settings) calls older than the setting. With task, it
// shows its progress as a task on the Background tasks page, like the old program. Returns the
// number of calls handled.
func (e *engine) archiveOldCalls(mode string, s archiveSettings, task bool) (int, error) {
	if s.olderThan <= 0 {
		return 0, nil
	}
	start := time.Now().UTC()
	// Old cut-off: DATE_SUB(DATE_FORMAT(NOW(), '%Y-%m-%d %H:30:00'), INTERVAL days DAY).
	cutoff := start.Truncate(time.Hour).Add(30*time.Minute).AddDate(0, 0, -s.olderThan)
	stopAt := archiveStopAt(start, s.till)

	var total int
	if err := e.db.QueryRow("SELECT COUNT(*) FROM calls WHERE calldate < ?", cutoff).Scan(&total); err != nil {
		return 0, err
	}
	if mode == "dry" {
		e.logf("archive old calls (dry): %d calls older than %s would be handled", total, cutoff.Format("2006-01-02 15:04"))
		return total, nil
	}

	var taskID int64
	if task {
		res, err := e.db.Exec(`INSERT INTO background_tasks (owner_id, user_id, task_id, status, created_at, started_at, data1)
		    VALUES (0, 0, 2, 'IN PROGRESS', NOW(), NOW(), ?)`, s.till)
		if err != nil {
			return 0, err
		}
		taskID, _ = res.LastInsertId()
	}
	setTask := func(q string, a ...any) {
		if taskID > 0 {
			if _, err := e.db.Exec(q, append(a, taskID)...); err != nil {
				e.logf("archive old calls: task %d: %v", taskID, err)
			}
		}
	}

	done, err := e.moveOldCalls(s, cutoff, stopAt, total, func(n int) {
		pct := 100.0
		if total > 0 {
			pct = float64(n) * 100 / float64(total)
		}
		var eta any
		if n > 0 && n < total {
			eta = time.Now().UTC().Add(time.Duration(float64(time.Since(start)) * float64(total-n) / float64(n)))
		}
		setTask("UPDATE background_tasks SET percent_completed = ?, expected_to_finish_at = ? WHERE id = ?", pct, eta)
	})
	if err == nil && s.deleteOlder > 0 {
		err = e.deleteArchivedCalls(s.deleteOlder)
	}
	if err != nil {
		setTask("UPDATE background_tasks SET status = 'FAILED', failed_at = NOW(), expected_to_finish_at = NULL, last_error = ? WHERE id = ?", truncate(err.Error(), 255))
		return done, err
	}
	pct := 100.0
	if total > 0 && done < total { // stopped at Archive_till: the rest goes next night
		pct = float64(done) * 100 / float64(total)
	}
	setTask("UPDATE background_tasks SET status = 'DONE', percent_completed = ?, finished_at = NOW(), expected_to_finish_at = NULL WHERE id = ?", pct)
	what := "archived"
	if s.deleteInstead {
		what = "deleted"
	}
	e.logf("archive old calls: %d of %d calls older than %s %s in %s", done, total, cutoff.Format("2006-01-02 15:04"), what, time.Since(start).Round(time.Millisecond))
	return done, nil
}

func truncate(s string, n int) string {
	if len(s) > n {
		return s[:n]
	}
	return s
}

// moveOldCalls does the work in batches of 250 calls (old BATCH_SIZE), each batch in one
// transaction, so a stop or a crash never leaves a call in both tables or in neither.
func (e *engine) moveOldCalls(s archiveSettings, cutoff, stopAt time.Time, total int, progress func(int)) (int, error) {
	callCols, err := e.commonColumns("calls", "calls_old")
	if err != nil {
		return 0, err
	}
	detailCols, err := e.commonColumns("call_details", "call_details_old")
	if err != nil {
		return 0, err
	}
	done := 0
	lastReport := time.Now()
	var from time.Time // continue from the last calldate: rows before it are gone already
	for round := 0; ; round++ {
		if !stopAt.IsZero() && !time.Now().UTC().Before(stopAt) {
			e.logf("archive old calls: Archive till %s reached, stopping (rest goes next time)", stopAt.Format("15:04"))
			return done, nil
		}
		if round > total/250+1000 { // loop guard
			return done, fmt.Errorf("possible loop after %d rounds", round)
		}
		rows, err := e.db.Query("SELECT id, calldate, IFNULL(disposition,'') FROM calls WHERE calldate >= ? AND calldate < ? ORDER BY calldate LIMIT 250", from, cutoff)
		if err != nil {
			return done, err
		}
		var keep, drop []string // keep = move to calls_old, drop = delete
		for rows.Next() {
			var id int64
			var disp string
			if err := rows.Scan(&id, &from, &disp); err != nil {
				rows.Close()
				return done, err
			}
			ids := strconv.FormatInt(id, 10)
			if s.deleteInstead || (s.onlyAnswered && disp != "ANSWERED") {
				drop = append(drop, ids)
			} else {
				keep = append(keep, ids)
			}
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return done, err
		}
		if len(keep)+len(drop) == 0 {
			progress(done)
			return done, nil
		}
		if err := e.archiveBatch(keep, drop, callCols, detailCols); err != nil {
			return done, err
		}
		done += len(keep) + len(drop)
		if time.Since(lastReport) >= 10*time.Second { // old PROGRESS_TIMER
			progress(done)
			lastReport = time.Now()
		}
	}
}

func (e *engine) archiveBatch(keep, drop []string, callCols, detailCols string) error {
	tx, err := e.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if len(keep) > 0 {
		list := strings.Join(keep, ",")
		res, err := tx.Exec("INSERT INTO calls_old (" + callCols + ") SELECT " + callCols + " FROM calls WHERE id IN (" + list + ")")
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); int(n) != len(keep) {
			return fmt.Errorf("tried to archive %d calls, %d were copied", len(keep), n)
		}
		if _, err := tx.Exec("INSERT INTO call_details_old (" + detailCols + ") SELECT " + detailCols + " FROM call_details WHERE call_id IN (" + list + ")"); err != nil {
			return err
		}
	}
	all := strings.Join(append(append([]string{}, keep...), drop...), ",")
	if _, err := tx.Exec("DELETE FROM call_details WHERE call_id IN (" + all + ")"); err != nil {
		return err
	}
	res, err := tx.Exec("DELETE FROM calls WHERE id IN (" + all + ")")
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); int(n) != len(keep)+len(drop) {
		return fmt.Errorf("tried to remove %d calls, %d were removed", len(keep)+len(drop), n)
	}
	return tx.Commit()
}

// deleteArchivedCalls: Delete_Archived_Calls_older_than (days) removes old rows from calls_old,
// 250 at a time like before.
func (e *engine) deleteArchivedCalls(days int) error {
	cutoff := time.Now().UTC().Truncate(time.Hour).Add(30*time.Minute).AddDate(0, 0, -days)
	for {
		tx, err := e.db.Begin()
		if err != nil {
			return err
		}
		if _, err := tx.Exec("DELETE call_details_old FROM call_details_old JOIN (SELECT id FROM calls_old WHERE calldate < ? ORDER BY calldate LIMIT 250) c ON c.id = call_details_old.call_id", cutoff); err != nil {
			tx.Rollback()
			return err
		}
		res, err := tx.Exec("DELETE FROM calls_old WHERE calldate < ? ORDER BY calldate LIMIT 250", cutoff)
		if err != nil {
			tx.Rollback()
			return err
		}
		if err := tx.Commit(); err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return nil
		}
	}
}

// tempTablesLoop: daily at 04:30 (old cron "30 4 * * *"), drop leftover import tables.
func (e *engine) tempTablesLoop() {
	for {
		now := time.Now().UTC()
		next := time.Date(now.Year(), now.Month(), now.Day(), 4, 30, 0, 0, time.UTC)
		if !next.After(now) {
			next = next.AddDate(0, 0, 1)
		}
		time.Sleep(next.Sub(now))
		if n, err := e.dropTempTables(); err != nil {
			e.logf("temporary tables: %v", err)
		} else if n > 0 {
			e.logf("temporary tables: dropped %d leftover import tables", n)
		}
	}
}

var tempTableRe = regexp.MustCompile(`^import_[A-Za-z0-9_]*_[0-9]+$`)

func (e *engine) dropTempTables() (int, error) {
	rows, err := e.db.Query(`SELECT table_name FROM information_schema.tables WHERE table_schema = DATABASE()
	    AND table_name REGEXP '^import_.*_[0-9]+$' AND create_time < NOW() - INTERVAL 1 DAY`)
	if err != nil {
		return 0, err
	}
	var names []string
	for rows.Next() {
		var n string
		if err := rows.Scan(&n); err != nil {
			rows.Close()
			return 0, err
		}
		if tempTableRe.MatchString(n) { // only plain names go into the DROP statement
			names = append(names, n)
		}
	}
	rows.Close()
	dropped := 0
	for _, n := range names {
		if _, err := e.db.Exec("DROP TABLE IF EXISTS `" + n + "`"); err != nil {
			return dropped, err
		}
		dropped++
	}
	return dropped, rows.Err()
}
