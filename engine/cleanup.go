package main

// Clean-up of the active calls list (activecalls) after a crash.
//
// Normally every call removes its own activecalls row in "cdr" (the hangup step). If Asterisk
// crashes or restarts, or the engine is down when a call ends, that step never runs and the row
// stays. Left alone, such rows would show on the Active calls page and, worse, count against the
// user's, device's and DID's call limits (220/221/219) and block new calls.
//
// The old MOR had no automatic clean-up (its page hid rows older than 2 hours and an admin could
// empty the list). Here, once a minute, the engine asks Asterisk which calls are really up and
// removes rows of this server older than a minute whose call Asterisk no longer has. If Asterisk
// cannot be asked, nothing is removed.

import (
	"strings"
	"time"
)

const staleAfter = 60 // seconds: younger rows may belong to a call that is just starting

func (e *engine) cleanupLoop(period time.Duration) {
	for {
		time.Sleep(period)
		if n, err := e.cleanupActive(); err != nil {
			e.logf("active calls clean-up: %v", err)
		} else if n > 0 {
			e.logf("active calls clean-up: removed %d calls that Asterisk no longer has", n)
		}
	}
}

// liveUniqueIDs returns the unique ids of every channel Asterisk has up right now.
func liveUniqueIDs() (map[string]bool, error) {
	lines, err := amiCommandOutput("core show channels concise")
	if err != nil {
		return nil, err
	}
	live := make(map[string]bool, len(lines))
	for _, l := range lines {
		// channel!context!exten!prio!state!app!data!callerid!account!peeraccount!amaflags!duration!bridge!uniqueid
		f := strings.Split(l, "!")
		if len(f) >= 14 {
			live[f[len(f)-1]] = true
		}
	}
	return live, nil
}

func (e *engine) cleanupActive() (int, error) {
	rows, err := e.db.Query(`SELECT id, IFNULL(uniqueid,'') FROM activecalls
	        WHERE server_id = ? AND start_time < UTC_TIMESTAMP() - INTERVAL ? SECOND`, e.serverID, staleAfter)
	if err != nil {
		return 0, err
	}
	type row struct {
		id  int64
		uid string
	}
	var old []row
	for rows.Next() {
		var r row
		if err := rows.Scan(&r.id, &r.uid); err != nil {
			rows.Close()
			return 0, err
		}
		old = append(old, r)
	}
	rows.Close()
	if err := rows.Err(); err != nil || len(old) == 0 {
		return 0, err
	}
	live, err := liveUniqueIDs()
	if err != nil {
		return 0, err
	}
	if live == nil { // no AMI configured: cannot tell, remove nothing
		return 0, nil
	}
	n := 0
	for _, r := range old {
		if live[r.uid] {
			continue
		}
		res, err := e.db.Exec("DELETE FROM activecalls WHERE id = ? AND IFNULL(uniqueid,'') = ?", r.id, r.uid)
		if err != nil {
			return n, err
		}
		if k, _ := res.RowsAffected(); k > 0 {
			n++
		}
	}
	return n, nil
}
