package main

// Server and device status, as on the old server:
//
//   - mor_retrieve_peers (cron every 10 min, reference/mor2nd/usr/src/mor/ami/mor_retrieve_peers.c)
//     wrote each SIP device's registration status (devices.reg_status, the coloured status on the
//     Devices and Providers lists) and Asterisk's version and uptime (Servers page). Here it runs
//     every minute inside "serve" and asks Asterisk 24 "pjsip show contacts".
//   - mor_server_loadstats (a service, x15/scripts/mor_server_loadstats.c) wrote CPU, load and
//     disk numbers every 10 s to server_loadstats (Stats -> Load stats, Servers page), kept
//     servers.hdd_free_space and load_ok current and deleted rows older than
//     "Delete Server Load stats older than" (30 days). Here it is the "loadstats" command, run by
//     the hoststats service in compose.yaml, which sees the machine's processes (pid: host).

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// ---------- device registration status and Asterisk version / uptime ----------

func (e *engine) peersLoop() {
	for {
		if err := e.updatePeers(); err != nil {
			e.logf("device status: %v", err)
		}
		if err := e.updateServerInfo(); err != nil {
			e.logf("server status: %v", err)
		}
		time.Sleep(time.Minute)
	}
}

// contactStatus turns a "pjsip show contacts" status into the words the old pages colour:
// "OK (n ms)" green, "LAGGED" yellow, "Unmonitored" white, "UNKNOWN" black, "UNREACHABLE" red.
func contactStatus(status, rtt string) string {
	switch status {
	case "Avail":
		if ms, err := strconv.ParseFloat(rtt, 64); err == nil {
			return fmt.Sprintf("OK (%d ms)", int(ms+0.5))
		}
		return "OK"
	case "NonQual":
		return "Unmonitored"
	case "Unavail":
		return "UNREACHABLE"
	default:
		return "UNKNOWN"
	}
}

// statusRank: with more than one contact for a device, the best one counts.
func statusRank(s string) int {
	switch {
	case strings.HasPrefix(s, "OK"):
		return 4
	case s == "Unmonitored":
		return 3
	case s == "UNREACHABLE":
		return 2
	}
	return 1
}

// parseContacts reads "pjsip show contacts" lines:
//
//	Contact:  prov_11/sip:88.99.138.208:5060                 e445e29beb Unavail         nan
func parseContacts(lines []string) map[string]string {
	out := map[string]string{}
	for _, l := range lines {
		f := strings.Fields(l)
		if len(f) < 5 || f[0] != "Contact:" || strings.HasPrefix(f[1], "<") {
			continue
		}
		aor, _, ok := strings.Cut(f[1], "/")
		if !ok {
			continue
		}
		s := contactStatus(f[3], f[4])
		if old, seen := out[aor]; !seen || statusRank(s) > statusRank(old) {
			out[aor] = s
		}
	}
	return out
}

func (e *engine) updatePeers() error {
	if os.Getenv("AMI_HOST") == "" {
		return nil
	}
	lines, err := amiCommandOutput("pjsip show contacts")
	if err != nil {
		return err // keep the last known statuses
	}
	status := parseContacts(lines)
	rows, err := e.db.Query("SELECT id, name, IFNULL(reg_status,'') FROM devices WHERE device_type = 'SIP'")
	if err != nil {
		return err
	}
	type change struct {
		id int64
		s  string
	}
	var changes []change
	for rows.Next() {
		var id int64
		var name, cur string
		if err := rows.Scan(&id, &name, &cur); err != nil {
			rows.Close()
			return err
		}
		s, ok := status[name]
		if !ok {
			s = "UNKNOWN" // not registered / no contact
		}
		if s != cur {
			changes = append(changes, change{id, s})
		}
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return err
	}
	for _, c := range changes { // only changed rows, so a quiet minute writes nothing
		if _, err := e.db.Exec("UPDATE devices SET reg_status = ?, server_id = ? WHERE id = ?", c.s, e.serverID, c.id); err != nil {
			return err
		}
	}
	return nil
}

// updateServerInfo: servers.version, uptime ("… \nLast reload: …" as before) and uptime_core.
func (e *engine) updateServerInfo() error {
	if os.Getenv("AMI_HOST") == "" {
		return nil
	}
	ver, err := amiCommandOutput("core show version")
	if err != nil {
		return err
	}
	up, err := amiCommandOutput("core show uptime")
	if err != nil {
		return err
	}
	secs, err := amiCommandOutput("core show uptime seconds")
	if err != nil {
		return err
	}
	version := ""
	for _, l := range ver {
		if f := strings.Fields(l); len(f) >= 2 && f[0] == "Asterisk" {
			version = f[1]
			break
		}
	}
	var system, reload string
	for _, l := range up {
		if v, ok := strings.CutPrefix(l, "System uptime: "); ok {
			system = strings.TrimSpace(v)
		} else if v, ok := strings.CutPrefix(l, "Last reload: "); ok {
			reload = strings.TrimSpace(v)
		}
	}
	uptimeCore := -1
	for _, l := range secs {
		if v, ok := strings.CutPrefix(l, "System uptime: "); ok {
			uptimeCore, _ = strconv.Atoi(strings.TrimSpace(v))
		}
	}
	if version == "" || system == "" {
		return fmt.Errorf("unexpected Asterisk answer")
	}
	uptime := system + " \nLast reload: " + reload
	_, err = e.db.Exec("UPDATE servers SET version = ?, uptime = ?, uptime_core = ? WHERE id = ?", version, uptime, uptimeCore, e.serverID)
	return err
}

// ---------- load stats ----------

type loadSample struct {
	cpu, load1, mysql, ruby, asterisk, java, hdd float64
}

// procTimes: CPU time (ticks) per process kind, highest single process (old: top, highest %CPU line).
type procSnap struct {
	at       time.Time
	cpuBusy  uint64 // /proc/stat user + nice
	cpuTotal uint64
	procs    map[int]procTick
	disk     map[string]uint64 // io_ticks (ms) per disk
}

type procTick struct {
	kind  string
	ticks uint64
}

// processKind groups processes the way the old graphs did.
func processKind(comm string) string {
	switch {
	case strings.HasPrefix(comm, "mysqld"), strings.HasPrefix(comm, "mariadbd"):
		return "mysql"
	case strings.HasPrefix(comm, "asterisk"):
		return "asterisk"
	case strings.HasPrefix(comm, "ruby"), strings.HasPrefix(comm, "puma"), strings.HasPrefix(comm, "rails"):
		return "ruby"
	case strings.HasPrefix(comm, "java"):
		return "java"
	}
	return ""
}

func readProcSnap(proc string) (procSnap, error) {
	s := procSnap{at: time.Now(), procs: map[int]procTick{}, disk: map[string]uint64{}}
	b, err := os.ReadFile(filepath.Join(proc, "stat"))
	if err != nil {
		return s, err
	}
	for _, l := range strings.Split(string(b), "\n") {
		f := strings.Fields(l)
		if len(f) > 8 && f[0] == "cpu" {
			for i, v := range f[1:9] { // user nice system idle iowait irq softirq steal
				n, _ := strconv.ParseUint(v, 10, 64)
				s.cpuTotal += n
				if i < 2 {
					s.cpuBusy += n
				}
			}
			break
		}
	}
	pids, _ := filepath.Glob(filepath.Join(proc, "[0-9]*"))
	for _, p := range pids {
		pid, err := strconv.Atoi(filepath.Base(p))
		if err != nil {
			continue
		}
		st, err := os.ReadFile(filepath.Join(p, "stat"))
		if err != nil {
			continue
		}
		// pid (comm) state ppid … utime(14) stime(15); comm may contain spaces, so cut at the last ")"
		str := string(st)
		open, end := strings.IndexByte(str, '('), strings.LastIndexByte(str, ')')
		if open < 0 || end < open {
			continue
		}
		kind := processKind(str[open+1 : end])
		if kind == "" {
			continue
		}
		f := strings.Fields(str[end+1:])
		if len(f) < 13 {
			continue
		}
		ut, _ := strconv.ParseUint(f[11], 10, 64)
		stt, _ := strconv.ParseUint(f[12], 10, 64)
		s.procs[pid] = procTick{kind, ut + stt}
	}
	if b, err := os.ReadFile(filepath.Join(proc, "diskstats")); err == nil {
		for _, l := range strings.Split(string(b), "\n") {
			f := strings.Fields(l)
			if len(f) < 13 || strings.HasPrefix(f[2], "loop") || strings.HasPrefix(f[2], "ram") {
				continue
			}
			n, _ := strconv.ParseUint(f[12], 10, 64)
			s.disk[f[2]] = n
		}
	}
	return s, nil
}

const clockTicks = 100 // USER_HZ on Linux

// diffSnaps turns two snapshots into percentages (process CPU as top shows it: 100 = one core).
func diffSnaps(a, b procSnap, load1 float64) loadSample {
	r := loadSample{load1: load1}
	if dt := b.cpuTotal - a.cpuTotal; dt > 0 && b.cpuTotal > a.cpuTotal {
		r.cpu = float64(b.cpuBusy-a.cpuBusy) * 100 / float64(dt)
	}
	secs := b.at.Sub(a.at).Seconds()
	if secs <= 0 {
		return r
	}
	for pid, p := range b.procs {
		old, ok := a.procs[pid]
		if !ok || p.ticks < old.ticks {
			continue
		}
		pct := float64(p.ticks-old.ticks) * 100 / clockTicks / secs
		switch p.kind {
		case "mysql":
			r.mysql = max(r.mysql, pct)
		case "ruby":
			r.ruby = max(r.ruby, pct)
		case "asterisk":
			r.asterisk = max(r.asterisk, pct)
		case "java":
			r.java = max(r.java, pct)
		}
	}
	for d, n := range b.disk { // old: highest %util in iostat
		if o, ok := a.disk[d]; ok && n >= o {
			r.hdd = max(r.hdd, min(100, float64(n-o)/10/secs))
		}
	}
	return r
}

func readLoad1(proc string) float64 {
	b, err := os.ReadFile(filepath.Join(proc, "loadavg"))
	if err != nil {
		return 0
	}
	f := strings.Fields(string(b))
	if len(f) == 0 {
		return 0
	}
	v, _ := strconv.ParseFloat(f[0], 64)
	return v
}

// hddFreePercent: 100 - used% of the root disk, as the old "df" based number.
func hddFreePercent(path string) (int, error) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(path, &st); err != nil {
		return 0, err
	}
	used := float64(st.Blocks-st.Bfree) * 100 / float64(st.Blocks-st.Bfree+st.Bavail)
	return 100 - int(used+0.5), nil
}

// loadStatsDelete: LOADSTATS_DELETE=off keeps old rows (local copy keeps the old server's graphs).
func loadStatsDelete() bool { return strings.ToLower(os.Getenv("LOADSTATS_DELETE")) != "off" }

type loadLimits struct{ hdd, cpu, load1, asterisk, mysql, ruby float64 }

func (e *engine) loadSettings() (gui, db loadLimits, keepDays int, err error) {
	keepDays = 30
	rows, err := e.db.Query(`SELECT name, IFNULL(value,'') FROM conflines WHERE owner_id = 0 AND name IN
	  ('GUI_HDD_utilisation','GUI_CPU_General_load','GUI_CPU_Loadstats','GUI_CPU_asterisk_process','GUI_CPU_Ruby_process',
	   'DB_HDD_utilisation','DB_CPU_General_load','DB_CPU_Loadstats','DB_CPU_MySQL_process','DB_CPU_asterisk_process',
	   'Delete_Server_Load_stats_older_than')`)
	if err != nil {
		return
	}
	defer rows.Close()
	for rows.Next() {
		var name, v string
		if err = rows.Scan(&name, &v); err != nil {
			return
		}
		f, _ := strconv.ParseFloat(strings.TrimSpace(v), 64)
		switch name {
		case "GUI_HDD_utilisation":
			gui.hdd = f
		case "GUI_CPU_General_load":
			gui.cpu = f
		case "GUI_CPU_Loadstats":
			gui.load1 = f
		case "GUI_CPU_asterisk_process":
			gui.asterisk = f
		case "GUI_CPU_Ruby_process":
			gui.ruby = f
		case "DB_HDD_utilisation":
			db.hdd = f
		case "DB_CPU_General_load":
			db.cpu = f
		case "DB_CPU_Loadstats":
			db.load1 = f
		case "DB_CPU_MySQL_process":
			db.mysql = f
		case "DB_CPU_asterisk_process":
			db.asterisk = f
		case "Delete_Server_Load_stats_older_than":
			keepDays = int(f)
		}
	}
	err = rows.Err()
	return
}

// overLimit: same checks as the old check_limits (a limit of 0 is off).
func overLimit(s loadSample, l loadLimits, core, isDB bool) string {
	over := func(v, lim float64) bool { return lim > 0 && v > lim }
	switch {
	case over(s.hdd, l.hdd):
		return "hdd"
	case over(s.cpu, l.cpu):
		return "cpu"
	case core && over(s.asterisk, l.asterisk):
		return "asterisk"
	case isDB && over(s.mysql, l.mysql):
		return "mysql"
	case over(s.load1, l.load1):
		return "load"
	case !isDB && over(s.ruby, l.ruby):
		return "ruby"
	}
	return ""
}

// loadStatsLoop: every 10 s write the average of the last 5 samples (as before).
func (e *engine) loadStatsLoop() {
	proc := env("HOST_PROC", "/proc")
	root := env("HOST_ROOT", "/")
	var hist []loadSample
	prev, err := readProcSnap(proc)
	if err != nil {
		e.logf("load stats: %v", err)
	}
	var gui, core, db, loadOK int
	if err := e.db.QueryRow("SELECT gui, core, db, load_ok FROM servers WHERE id = ?", e.serverID).Scan(&gui, &core, &db, &loadOK); err != nil {
		e.logf("load stats: server %d: %v", e.serverID, err)
	}
	e.logf("load stats: server %d (gui %d, core %d, db %d), every 10 s from %s", e.serverID, gui, core, db, proc)
	lastMinute, lastHour := time.Time{}, time.Time{}
	for {
		time.Sleep(10 * time.Second)
		cur, err := readProcSnap(proc)
		if err != nil {
			e.logf("load stats: %v", err)
			continue
		}
		s := diffSnaps(prev, cur, readLoad1(proc))
		prev = cur
		hist = append(hist, s)
		if len(hist) > 5 {
			hist = hist[1:]
		}
		var a loadSample
		for _, h := range hist {
			a.cpu += h.cpu / float64(len(hist))
			a.load1 += h.load1 / float64(len(hist))
			a.mysql += h.mysql / float64(len(hist))
			a.ruby += h.ruby / float64(len(hist))
			a.asterisk += h.asterisk / float64(len(hist))
			a.java += h.java / float64(len(hist))
			a.hdd += h.hdd / float64(len(hist))
		}
		if _, err := e.db.Exec(`INSERT INTO server_loadstats (server_id, datetime, cpu_general_load, cpu_loadstats1, cpu_mysql_load,
		    cpu_ruby_load, cpu_asterisk_load, hdd_util, cpu_java_load) VALUES (?, UTC_TIMESTAMP(), ?, ?, ?, ?, ?, ?, ?)`,
			e.serverID, a.cpu, a.load1, a.mysql, a.ruby, a.asterisk, a.hdd, a.java); err != nil {
			e.logf("load stats: %v", err)
			continue
		}
		guiL, dbL, keepDays, err := e.loadSettings()
		if err != nil {
			e.logf("load stats: %v", err)
			continue
		}
		ok, why := 1, ""
		if db == 1 {
			if w := overLimit(a, dbL, core == 1, true); w != "" {
				ok, why = 0, "DB "+w
			}
		}
		if gui == 1 && ok == 1 {
			if w := overLimit(a, guiL, core == 1, false); w != "" {
				ok, why = 0, "GUI "+w
			}
		}
		if ok != loadOK {
			if _, err := e.db.Exec("UPDATE servers SET load_ok = ? WHERE id = ?", ok, e.serverID); err == nil {
				e.logf("load stats: load OK %d -> %d %s", loadOK, ok, why)
				loadOK = ok
			}
		}
		if time.Since(lastMinute) >= time.Minute {
			lastMinute = time.Now()
			if free, err := hddFreePercent(root); err == nil {
				if _, err := e.db.Exec("UPDATE servers SET hdd_free_space = ? WHERE id = ?", free, e.serverID); err != nil {
					e.logf("load stats: %v", err)
				}
			}
		}
		if keepDays > 0 && loadStatsDelete() && time.Since(lastHour) >= time.Hour {
			lastHour = time.Now()
			var total int64
			for { // in small batches, so the table is never locked for long
				res, err := e.db.Exec("DELETE FROM server_loadstats WHERE datetime < UTC_TIMESTAMP() - INTERVAL ? DAY ORDER BY datetime LIMIT 5000", keepDays)
				if err != nil {
					e.logf("load stats: %v", err)
					break
				}
				n, _ := res.RowsAffected()
				total += n
				if n < 5000 {
					break
				}
			}
			if total > 0 {
				e.logf("load stats: deleted %d rows older than %d days", total, keepDays)
			}
		}
	}
}
