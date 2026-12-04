package main

// LCR time periods (LCR edit page, "Time periods"): during a period the call uses another LCR
// (lcr_timeperiods.lcr_id) instead of the main one. Up to 5 periods per LCR; a period is used only
// when it is active and has an LCR. Each part is a range: hour:minute, weekday (Sunday=1 ...
// Saturday=7, as on the old page), day of month and month. An empty part means "any". A range whose
// start is after its end wraps around (22:00-06:00, Friday-Monday, December-February). The first
// matching period (lowest id) wins. Active periods are kept in memory and re-read every 3 s.
//
// The old call engine (app_mor) is closed source and the old server had no active periods, so this
// follows the old page's meaning; it could not be checked against old calls.

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

func inRange(v, start, end int) bool {
	if start <= end {
		return v >= start && v <= end
	}
	return v >= start || v <= end // wraps around
}

// lcrPeriod: one active time period (nil fields: that part is empty = any).
type lcrPeriod struct {
	lcrID                int64
	startMin, endMin     int // minutes since midnight, -1: any time
	startWday, endWday   int // 1-7, 0: any day of the week
	startDay, endDay     int // 1-31, 0: any day of the month
	startMonth, endMonth int // 1-12, 0: any month
}

// loadLcrPeriods reads every active period into memory (a few rows), so calls need no query.
func (e *engine) loadLcrPeriods() error {
	rows, err := e.db.Query(`SELECT main_lcr_id, lcr_id, start_hour, end_hour, IFNULL(start_minute,0), IFNULL(end_minute,59),
	        IFNULL(start_weekday,''), IFNULL(end_weekday,''), IFNULL(start_day,0), IFNULL(end_day,0),
	        IFNULL(start_month,0), IFNULL(end_month,0)
	      FROM lcr_timeperiods WHERE active = 1 AND lcr_id > 0 ORDER BY id`)
	if err != nil {
		return err
	}
	defer rows.Close()
	m := map[int64][]lcrPeriod{}
	for rows.Next() {
		var main int64
		var p lcrPeriod
		var sh, eh sql.NullInt64
		var sm, em int
		var swd, ewd string
		if err := rows.Scan(&main, &p.lcrID, &sh, &eh, &sm, &em, &swd, &ewd, &p.startDay, &p.endDay, &p.startMonth, &p.endMonth); err != nil {
			return err
		}
		p.startMin, p.endMin = -1, -1
		if sh.Valid && eh.Valid {
			p.startMin, p.endMin = int(sh.Int64)*60+sm, int(eh.Int64)*60+em
		}
		s, err1 := strconv.Atoi(strings.TrimSpace(swd))
		en, err2 := strconv.Atoi(strings.TrimSpace(ewd))
		if err1 == nil && err2 == nil {
			p.startWday, p.endWday = s, en
		}
		if p.startDay <= 0 || p.endDay <= 0 {
			p.startDay, p.endDay = 0, 0
		}
		if p.startMonth <= 0 || p.endMonth <= 0 {
			p.startMonth, p.endMonth = 0, 0
		}
		m[main] = append(m[main], p)
	}
	if err := rows.Err(); err != nil {
		return err
	}
	e.lcrPeriods.Store(&m)
	return nil
}

func (e *engine) lcrPeriodLoop(period time.Duration) {
	for range time.Tick(period) {
		if err := e.loadLcrPeriods(); err != nil {
			e.logf("LCR time periods: %v", err)
		}
	}
}

// lcrByTime: the LCR to use now. The periods are loaded on first use if no loop keeps them.
func (e *engine) lcrByTime(mainLcrID int64, now time.Time) (int64, error) {
	m := e.lcrPeriods.Load()
	if m == nil {
		if err := e.loadLcrPeriods(); err != nil {
			return mainLcrID, err
		}
		m = e.lcrPeriods.Load()
	}
	for _, p := range (*m)[mainLcrID] {
		if p.startMin >= 0 && !inRange(now.Hour()*60+now.Minute(), p.startMin, p.endMin) {
			continue
		}
		if p.startWday > 0 && !inRange(int(now.Weekday())+1, p.startWday, p.endWday) {
			continue
		}
		if p.startDay > 0 && !inRange(now.Day(), p.startDay, p.endDay) {
			continue
		}
		if p.startMonth > 0 && !inRange(int(now.Month()), p.startMonth, p.endMonth) {
			continue
		}
		return p.lcrID, nil
	}
	return mainLcrID, nil
}
