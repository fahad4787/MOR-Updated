package main

// "route": called by the dial plan when a customer's phone dials a number. Works out who is
// calling, applies localisation rules (tech prefixes), picks the providers from the user's LCR
// and hands the dial strings back to the dial plan. Same rules as the old app_mor; see
// docs/ENGINE.md for what is ported so far.

import (
	"database/sql"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

// MOR's own hangup codes (table hangupcausecodes).
const (
	hgcUnknownCaller = 200
	hgcUserBlocked   = 201
	hgcNoProviders   = 204
)

type caller struct {
	DeviceID   int64
	UserID     int64
	OwnerID    int64
	LocationID int64
	LcrID      int64
	TariffID   int64
	Blocked    bool
}

type locRule struct {
	LocationID int64
	Cut, Add   string
	LcrID      int64
	TariffID   int64
}

type route struct {
	ProviderID   int64
	DialString   string
	Timeout      int
	NextOn       string // DIALSTATUS values that move on to the next provider
	Priority     int
	Rate         float64
	ProviderName string
}

func (e *engine) lookupCaller(deviceID int64) (*caller, error) {
	c := &caller{DeviceID: deviceID}
	var blocked int
	err := e.stmtCaller.QueryRow(deviceID).Scan(&c.UserID, &c.OwnerID, &c.LocationID, &c.LcrID, &c.TariffID, &blocked)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	c.Blocked = blocked == 1
	return c, err
}

// likeCut: old MOR compares SUBSTRING(dst,1,LENGTH(cut)) LIKE cut, with X meaning any digit.
func likeCut(dst, cut string) bool {
	if len(cut) > len(dst) {
		return false
	}
	for i := 0; i < len(cut); i++ {
		if (cut[i] == 'X' || cut[i] == 'x') && dst[i] >= '0' && dst[i] <= '9' {
			continue
		}
		if cut[i] != dst[i] {
			return false
		}
	}
	return true
}

// localize applies the best matching "dst" localisation rule: longest cut wins
// (ORDER BY location_id DESC, LENGTH(REPLACE(UPPER(cut),'X',”)) DESC in the old engine).
func (e *engine) localize(c *caller, dst string) (string, *locRule, error) {
	rows, err := e.stmtLocRules.Query(c.LocationID, len(dst), c.DeviceID)
	if err != nil {
		return dst, nil, err
	}
	defer rows.Close()
	var best *locRule
	bestLen := -1
	for rows.Next() {
		var r locRule
		if err := rows.Scan(&r.LocationID, &r.Cut, &r.Add, &r.LcrID, &r.TariffID); err != nil {
			return dst, nil, err
		}
		if r.Cut != "" && !likeCut(dst, r.Cut) {
			continue
		}
		l := len(strings.NewReplacer("X", "", "x", "").Replace(r.Cut))
		if best == nil || r.LocationID > best.LocationID || (r.LocationID == best.LocationID && l > bestLen) {
			rr := r
			best, bestLen = &rr, l
		}
	}
	if best == nil {
		return dst, nil, rows.Err()
	}
	return best.Add + dst[len(best.Cut):], best, rows.Err()
}

func prefixesOf(number string) []any {
	out := make([]any, 0, len(number))
	for i := 1; i <= len(number); i++ {
		out = append(out, number[:i])
	}
	return out
}

// dayType: FD (free day: weekend or a date in the "days" table) or WD (work day).
func (e *engine) dayType(now time.Time) string {
	var dt string
	if err := e.db.QueryRow("SELECT daytype FROM days WHERE date = ? LIMIT 1", now.Format("2006-01-02")).Scan(&dt); err == nil && dt != "" {
		return dt
	}
	if wd := now.Weekday(); wd == time.Saturday || wd == time.Sunday {
		return "FD"
	}
	return "WD"
}

// providers returns the LCR's providers that have a rate for this number, best first.
func (e *engine) providers(lcrID int64, number string, now time.Time) ([]route, error) {
	var order string
	var noFailover int
	if err := e.db.QueryRow("SELECT `order`, no_failover FROM lcrs WHERE id = ?", lcrID).Scan(&order, &noFailover); err != nil {
		if err == sql.ErrNoRows {
			return nil, nil
		}
		return nil, err
	}
	prefixes := prefixesOf(number)
	q := `SELECT p.id, p.name, IFNULL(p.timeout,60), p.cut_a, IFNULL(p.add_a,''),
	        IFNULL(p.interpret_noanswer_as_failed,0), IFNULL(p.interpret_busy_as_failed,0),
	        lp.priority, IFNULL(d.name,''), r.prefix, rd.rate, IFNULL(rd.blocked,0), IFNULL(cur.exchange_rate,1)
	      FROM lcrproviders lp
	      JOIN providers p ON p.id = lp.provider_id AND p.active = 1
	      JOIN tariffs t ON t.id = p.tariff_id
	      JOIN rates r ON r.tariff_id = t.id AND r.prefix IN (?` + strings.Repeat(",?", len(prefixes)-1) + `)
	                   AND (r.effective_from < NOW() OR r.effective_from IS NULL)
	      JOIN ratedetails rd ON rd.rate_id = r.id AND (rd.daytype = ? OR rd.daytype = '')
	                   AND ? BETWEEN rd.start_time AND rd.end_time
	      LEFT JOIN devices d ON d.id = p.device_id
	      LEFT JOIN currencies cur ON cur.name = t.currency
	      WHERE lp.lcr_id = ? AND lp.active = 1
	      ORDER BY LENGTH(r.prefix) DESC, r.effective_from DESC`
	args := append(prefixes, e.dayType(now), now.Format("15:04:05"), lcrID)
	rows, err := e.db.Query(q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	seen := map[int64]bool{}
	var out []route
	for rows.Next() {
		var (
			r              route
			cutA, na, busy int
			addA, dev, pfx string
			blocked        int
			exch           float64
		)
		if err := rows.Scan(&r.ProviderID, &r.ProviderName, &r.Timeout, &cutA, &addA, &na, &busy,
			&r.Priority, &dev, &pfx, &r.Rate, &blocked, &exch); err != nil {
			return nil, err
		}
		if seen[r.ProviderID] { // first row per provider = longest prefix (GROUP BY in the old query)
			continue
		}
		seen[r.ProviderID] = true
		if blocked == 1 || dev == "" {
			continue
		}
		if exch > 0 {
			r.Rate /= exch
		}
		num, err := e.providerNumber(r.ProviderID, number, cutA, addA)
		if err != nil {
			return nil, err
		}
		r.DialString = fmt.Sprintf("PJSIP/%s@%s", num, dev)
		next := []string{"CHANUNAVAIL", "CONGESTION"}
		if na == 1 {
			next = append(next, "NOANSWER")
		}
		if busy == 1 {
			next = append(next, "BUSY")
		}
		r.NextOn = strings.Join(next, "-")
		out = append(out, r)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	switch order {
	case "price":
		sort.SliceStable(out, func(i, j int) bool { return out[i].Rate < out[j].Rate })
	default: // "priority"; "percent" (load sharing) is not used on this server yet
		sort.SliceStable(out, func(i, j int) bool { return out[i].Priority < out[j].Priority })
	}
	if noFailover == 1 && len(out) > 1 {
		out = out[:1]
	}
	return out, nil
}

// providerNumber: provider's own number rewrite (cut_a/add_a) and its "dst" provider rules
// (for example a tech prefix the provider wants in front of every number).
func (e *engine) providerNumber(providerID int64, number string, cutA int, addA string) (string, error) {
	if cutA > 0 && cutA <= len(number) {
		number = number[cutA:]
	}
	number = addA + number
	var cut, add string
	err := e.stmtProvRule.QueryRow(providerID, len(number)).Scan(&cut, &add)
	switch {
	case err == sql.ErrNoRows:
		return number, nil
	case err != nil:
		return "", err
	}
	if cut == "-" {
		cut = ""
	}
	if strings.HasPrefix(number, cut) {
		number = add + number[len(cut):]
	}
	return number, nil
}

// decision is what the engine decides for one call, before anything is dialled.
type decision struct {
	Caller    *caller
	Localized string
	LcrID     int64
	Routes    []route
	FailCode  int // MOR hangup code when the call is refused, else 0
	FailWhy   string
}

// decide: who is calling, localisation, LCR and providers. Read-only (used by bench-route too).
func (e *engine) decide(deviceID int64, dst string, now time.Time) (*decision, error) {
	d := &decision{Localized: dst}
	c, err := e.lookupCaller(deviceID)
	if err != nil {
		return nil, err
	}
	d.Caller = c
	if c == nil || c.UserID <= 0 {
		d.FailCode, d.FailWhy = hgcUnknownCaller, "unknown caller"
		return d, nil
	}
	if c.Blocked {
		d.FailCode, d.FailWhy = hgcUserBlocked, "user blocked"
		return d, nil
	}
	localized, rule, err := e.localize(c, dst)
	if err != nil {
		return nil, err
	}
	d.Localized = localized
	d.LcrID = c.LcrID
	if rule != nil && rule.LcrID > 0 {
		d.LcrID = rule.LcrID
	}
	if d.Routes, err = e.providers(d.LcrID, localized, now); err != nil {
		return nil, err
	}
	return d, nil
}

func (e *engine) handleRoute(s *agiSession) error {
	start := time.Now()
	dst := strings.TrimPrefix(s.env["agi_extension"], "+")
	deviceID, _ := strconv.ParseInt(s.env["agi_accountcode"], 10, 64)

	d, err := e.decide(deviceID, dst, time.Now().UTC())
	if err != nil {
		return err
	}
	if d.FailCode != 0 {
		e.logf("route %s dev=%d dst=%s: %s (%d) in %s", s.env["agi_uniqueid"], deviceID, dst, d.FailWhy, d.FailCode, time.Since(start))
		_ = s.set("MOR_DIAL_COUNT", "0")
		return s.set("MOR_HGC", strconv.Itoa(d.FailCode))
	}
	c, localized, lcrID, routes := d.Caller, d.Localized, d.LcrID, d.Routes

	// Active calls screen: one row while the call is up, removed by "cdr".
	firstProv := int64(0)
	if len(routes) > 0 {
		firstProv = routes[0].ProviderID
	}
	res, err := e.db.Exec(`INSERT INTO activecalls (server_id, uniqueid, start_time, src, dst, src_device_id, channel,
	        provider_id, user_id, owner_id, localized_dst, callerid_name)
	        VALUES (?, ?, UTC_TIMESTAMP(), ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		e.serverID, s.env["agi_uniqueid"], s.env["agi_callerid"], dst, c.DeviceID, s.env["agi_channel"],
		firstProv, c.UserID, c.OwnerID, localized, s.env["agi_calleridname"])
	if err != nil {
		return err
	}
	activeID, _ := res.LastInsertId()

	vars := [][2]string{
		{"MOR_USER_ID", strconv.FormatInt(c.UserID, 10)},
		{"MOR_OWNER_ID", strconv.FormatInt(c.OwnerID, 10)},
		{"MOR_DEVICE_ID", strconv.FormatInt(c.DeviceID, 10)},
		{"MOR_DST", dst},
		{"MOR_LOCALIZED_DST", localized},
		{"MOR_ACTIVECALL_ID", strconv.FormatInt(activeID, 10)},
		{"MOR_DIAL_COUNT", strconv.Itoa(len(routes))},
	}
	for i, r := range routes {
		n := strconv.Itoa(i + 1)
		vars = append(vars,
			[2]string{"MOR_DIAL_" + n, r.DialString},
			[2]string{"MOR_PROV_" + n, strconv.FormatInt(r.ProviderID, 10)},
			[2]string{"MOR_TIMEOUT_" + n, strconv.Itoa(r.Timeout)},
			[2]string{"MOR_NEXT_ON_" + n, r.NextOn})
	}
	if len(routes) == 0 {
		vars = append(vars, [2]string{"MOR_HGC", strconv.Itoa(hgcNoProviders)})
	}
	for _, v := range vars {
		if err := s.set(v[0], v[1]); err != nil {
			return err
		}
	}
	names := make([]string, len(routes))
	for i, r := range routes {
		names[i] = r.ProviderName
	}
	e.logf("route %s dev=%d user=%d dst=%s -> %s lcr=%d providers=[%s] in %s",
		s.env["agi_uniqueid"], c.DeviceID, c.UserID, dst, localized, lcrID, strings.Join(names, ", "), time.Since(start))
	return nil
}
