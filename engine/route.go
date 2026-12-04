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
	hgcUnknownCaller   = 200
	hgcUserBlocked     = 201
	hgcNoUserRate      = 203 // no rate for this number in the user's tariff
	hgcNoProviders     = 204
	hgcBalanceTooShort = 210 // money left, but not enough for the shortest billable call
	hgcLowBalance      = 211
	hgcBalanceInUse    = 212 // the rest of the money is used by the user's other calls
	hgcUserCallLimit   = 220
	hgcDeviceCallLimit = 221
	hgcLossCall        = 224 // every provider costs more than the user pays (loss calls not allowed)
	hgcBlockedRate     = 260 // destination blocked in the user's tariff
)

type caller struct {
	DeviceID   int64
	UserID     int64
	OwnerID    int64
	LocationID int64
	LcrID      int64
	TariffID   int64
	Blocked    bool

	Balance, Frozen, Credit float64
	Postpaid, AllowLoss     bool
	UserCallLimit           int
	DevCallLimit            int
	DevMaxTimeout           int
	TariffPurpose           string
}

// unlimited: postpaid with credit -1 ("unlimited credit") has no balance check and no time limit.
func (c *caller) unlimited() bool { return c.Postpaid && c.Credit == -1 }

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
	Rate         float64 // per minute, default currency
	ProviderName string
	Bill         billRate
	MaxSecs      int // call time limit after answer (Dial S() option)
}

func (e *engine) lookupCaller(deviceID int64) (*caller, error) {
	c := &caller{DeviceID: deviceID}
	var blocked, postpaid, allowLoss int
	err := e.stmtCaller.QueryRow(deviceID).Scan(&c.UserID, &c.OwnerID, &c.LocationID, &c.LcrID, &c.TariffID, &blocked,
		&c.Balance, &c.Frozen, &c.Credit, &postpaid, &allowLoss, &c.UserCallLimit, &c.DevCallLimit, &c.DevMaxTimeout,
		&c.TariffPurpose)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	c.Blocked = blocked == 1
	c.Postpaid = postpaid == 1
	c.AllowLoss = allowLoss == 1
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
// maxRate >= 0: skip providers dearer than the user's rate (old "loss calls not allowed");
// skipped counts them.
func (e *engine) providers(lcrID int64, number string, now time.Time, dayType string, maxRate float64) (out []route, skipped int, err error) {
	var order string
	var noFailover int
	if err := e.db.QueryRow("SELECT `order`, no_failover FROM lcrs WHERE id = ?", lcrID).Scan(&order, &noFailover); err != nil {
		if err == sql.ErrNoRows {
			return nil, 0, nil
		}
		return nil, 0, err
	}
	prefixes := prefixesOf(number)
	q := `SELECT p.id, p.name, IFNULL(p.timeout,60), p.cut_a, IFNULL(p.add_a,''),
	        IFNULL(p.interpret_noanswer_as_failed,0), IFNULL(p.interpret_busy_as_failed,0),
	        lp.priority, IFNULL(d.name,''), r.prefix, rd.rate, IFNULL(rd.blocked,0), IFNULL(cur.exchange_rate,1),
	        IFNULL(rd.increment_s,1), IFNULL(rd.min_time,0), IFNULL(rd.connection_fee,0), IFNULL(d.max_timeout,0)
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
	args := append(prefixes, dayType, now.Format("15:04:05"), lcrID)
	rows, err := e.db.Query(q, args...)
	if err != nil {
		return nil, 0, err
	}
	defer rows.Close()

	seen := map[int64]bool{}
	for rows.Next() {
		var (
			r              route
			cutA, na, busy int
			addA, dev, pfx string
			blocked        int
			exch           float64
			devMax         int
		)
		if err := rows.Scan(&r.ProviderID, &r.ProviderName, &r.Timeout, &cutA, &addA, &na, &busy,
			&r.Priority, &dev, &pfx, &r.Rate, &blocked, &exch, &r.Bill.Inc, &r.Bill.Min, &r.Bill.CF, &devMax); err != nil {
			return nil, 0, err
		}
		if seen[r.ProviderID] { // first row per provider = longest prefix (GROUP BY in the old query)
			continue
		}
		seen[r.ProviderID] = true
		if blocked == 1 || dev == "" {
			continue
		}
		r.Bill.Prefix, r.Bill.Rate, r.Bill.Exch = pfx, r.Rate, exch
		r.Rate = r.Bill.RateDefault()
		r.MaxSecs = devMax
		if maxRate >= 0 && r.Rate > maxRate {
			skipped++
			continue
		}
		num, err := e.providerNumber(r.ProviderID, number, cutA, addA)
		if err != nil {
			return nil, 0, err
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
		return nil, 0, err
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
	return out, skipped, nil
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
	TariffID  int64 // user tariff used for this call (a location rule can change it)
	Routes    []route
	UserRate  *billRate
	Timeout   int     // call time limit in seconds (before each provider's own limit)
	Spent     float64 // cost so far of the user's other answered calls
	FailCode  int     // MOR hangup code when the call is refused, else 0
	FailWhy   string
	DID       *didInfo // set when the call is for one of our DIDs
}

func (d *decision) refuse(code int, why string) (*decision, error) {
	d.FailCode, d.FailWhy = code, why
	return d, nil
}

// decide: who is calling, limits, localisation, user rate, balance and time limit, LCR and
// providers. Read-only (used by bench-route and check-routes too). With replay set (checking old
// calls) the balance and call limits are skipped: today's balances say nothing about old calls.
func (e *engine) decide(deviceID int64, dst string, now time.Time, replay bool) (*decision, error) {
	d := &decision{Localized: dst}
	c, err := e.lookupCaller(deviceID)
	if err != nil {
		return nil, err
	}
	d.Caller = c
	if c == nil {
		return d.refuse(hgcUnknownCaller, "unknown caller")
	}
	// A provider's device (user id -1) may only call our DIDs.
	if c.UserID <= 0 {
		di, err := e.lookupDID(dst)
		if err != nil {
			return nil, err
		}
		if di == nil {
			return d.refuse(hgcUnknownCaller, "unknown caller (provider call to a number that is not our DID)")
		}
		return e.decideDID(d, c, di, now, replay)
	}
	if c.Blocked {
		return d.refuse(hgcUserBlocked, "user blocked")
	}

	// The user's calls in progress: how many, and what the answered ones cost so far.
	if !replay {
		var active int
		if err := e.stmtUserActive.QueryRow(c.UserID, c.UserID).Scan(&active, &d.Spent); err != nil {
			return nil, err
		}
		if c.UserCallLimit > 0 && active >= c.UserCallLimit {
			return d.refuse(hgcUserCallLimit, fmt.Sprintf("user call limit %d reached", c.UserCallLimit))
		}
		if c.DevCallLimit > 0 {
			var devActive int
			if err := e.stmtDevActive.QueryRow(c.DeviceID).Scan(&devActive); err != nil {
				return nil, err
			}
			if devActive >= c.DevCallLimit {
				return d.refuse(hgcDeviceCallLimit, fmt.Sprintf("device call limit %d reached", c.DevCallLimit))
			}
		}
	}

	localized, rule, err := e.localize(c, dst)
	if err != nil {
		return nil, err
	}
	d.Localized = localized
	// A customer dialling one of our active DIDs is connected inside the switch.
	if e.maybeDID(localized) {
		if di, err := e.lookupDID(localized); err != nil {
			return nil, err
		} else if di != nil && di.Status == "active" {
			return e.decideDID(d, c, di, now, replay)
		}
	}
	d.LcrID = c.LcrID
	if rule != nil && rule.LcrID > 0 {
		d.LcrID = rule.LcrID
	}
	lid, err := e.lcrByTime(d.LcrID, now)
	if err != nil {
		return nil, err
	}
	d.LcrID = lid
	dt := e.dayType(now)

	// User's tariff: a location rule can switch the call to another tariff (old engine: "Rereading
	// user/device data based on tariff id"). This server uses that for per-customer dial codes.
	d.TariffID = c.TariffID
	purpose := c.TariffPurpose
	if rule != nil && rule.TariffID > 0 && rule.TariffID != c.TariffID {
		d.TariffID = rule.TariffID
		if err := e.stmtTariff.QueryRow(d.TariffID).Scan(&purpose); err == sql.ErrNoRows {
			return d.refuse(hgcNoUserRate, fmt.Sprintf("location rule tariff %d does not exist", d.TariffID))
		} else if err != nil {
			return nil, err
		}
	}
	// Retail ("user") tariffs are not ported yet; wholesale and provider tariffs are both priced per minute.
	if purpose == "user" {
		return d.refuse(hgcNoUserRate, "user tariff is a retail tariff (not ported yet)")
	}
	if d.UserRate, err = e.userRate(d.TariffID, localized, now, dt); err != nil {
		return nil, err
	}
	if d.UserRate == nil {
		return d.refuse(hgcNoUserRate, "no rate for this number in the user's tariff")
	}
	if d.UserRate.Blocked {
		return d.refuse(hgcBlockedRate, "destination blocked in the user's tariff")
	}

	// Balance and call time limit.
	d.Timeout = e.globalTimeout
	if !replay && !c.unlimited() {
		avail := c.Balance - c.Frozen
		if c.Postpaid {
			avail += c.Credit
		}
		if avail <= 0 {
			return d.refuse(hgcLowBalance, fmt.Sprintf("low balance (%.4f)", avail))
		}
		if avail-d.Spent <= 0 {
			return d.refuse(hgcBalanceInUse, "balance used by the user's other calls")
		}
		if d.Timeout = callTimeLimit(avail-d.Spent, d.UserRate, e.globalTimeout); d.Timeout == 0 {
			return d.refuse(hgcBalanceTooShort, "balance too low for the shortest billable call")
		}
	}
	if c.DevMaxTimeout > 0 && c.DevMaxTimeout < d.Timeout {
		d.Timeout = c.DevMaxTimeout
	}

	maxRate := -1.0
	if !c.AllowLoss {
		maxRate = d.UserRate.RateDefault()
	}
	routes, skipped, err := e.providers(d.LcrID, localized, now, dt, maxRate)
	if err != nil {
		return nil, err
	}
	for i := range routes {
		if routes[i].MaxSecs <= 0 || routes[i].MaxSecs > d.Timeout {
			routes[i].MaxSecs = d.Timeout
		}
	}
	d.Routes = routes
	if len(routes) == 0 && skipped > 0 {
		return d.refuse(hgcLossCall, fmt.Sprintf("%d providers cost more than the user's rate", skipped))
	}
	if len(routes) == 0 {
		return d.refuse(hgcNoProviders, "no provider for this number")
	}
	return d, nil
}

func (e *engine) handleRoute(s *agiSession) error {
	start := time.Now()
	dst := strings.TrimPrefix(s.env["agi_extension"], "+")
	deviceID, _ := strconv.ParseInt(s.env["agi_accountcode"], 10, 64)

	d, err := e.decide(deviceID, dst, time.Now().UTC(), false)
	if err != nil {
		return err
	}
	tDecide := time.Since(start)
	if d.FailCode != 0 {
		e.logf("route %s dev=%d dst=%s: %s (%d) in %s", s.env["agi_uniqueid"], deviceID, dst, d.FailWhy, d.FailCode, tDecide)
		// Like the old engine, a refused call keeps its user, device and rewritten number in call history.
		if c := d.Caller; c != nil {
			_ = s.set("MOR_USER_ID", strconv.FormatInt(c.UserID, 10))
			_ = s.set("MOR_OWNER_ID", strconv.FormatInt(c.OwnerID, 10))
			_ = s.set("MOR_DEVICE_ID", strconv.FormatInt(c.DeviceID, 10))
		}
		if d.Localized != "" {
			_ = s.set("MOR_LOCALIZED_DST", d.Localized)
		}
		for _, v := range didVars(d.DID) {
			_ = s.set(v[0], v[1])
		}
		_ = s.set("MOR_DIAL_COUNT", "0")
		return s.set("MOR_HGC", strconv.Itoa(d.FailCode))
	}
	c, localized, lcrID, routes, ur := d.Caller, d.Localized, d.LcrID, d.Routes, d.UserRate

	// Active calls screen and balance check: one row while the call is up, removed by "cdr".
	var didID, dstUserID, dstDeviceID int64
	var didOwnerRate any // NULL unless a DID owner pays for the call while it runs
	if di := d.DID; di != nil {
		didID, dstUserID, dstDeviceID = di.ID, di.OwnerID, di.DeviceID
		if di.OwnerPays && di.Owner.Rate > 0 && !di.OwnerUnlimited {
			didOwnerRate = di.Owner.RateDefault()
		}
	}
	res, err := e.db.Exec(`INSERT INTO activecalls (server_id, uniqueid, start_time, src, dst, src_device_id, channel,
	        provider_id, user_id, owner_id, localized_dst, callerid_name, user_rate, prefix, did_id, dst_user_id, dst_device_id, did_owner_rate)
	        VALUES (?, ?, UTC_TIMESTAMP(), ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		e.serverID, s.env["agi_uniqueid"], s.env["agi_callerid"], dst, c.DeviceID, s.env["agi_channel"],
		routes[0].ProviderID, c.UserID, c.OwnerID, localized, s.env["agi_calleridname"], ur.RateDefault(), ur.Prefix,
		didID, dstUserID, dstDeviceID, didOwnerRate)
	if err != nil {
		return err
	}
	activeID, _ := res.LastInsertId()
	tInsert := time.Since(start)

	vars := [][2]string{
		{"MOR_USER_ID", strconv.FormatInt(c.UserID, 10)},
		{"MOR_OWNER_ID", strconv.FormatInt(c.OwnerID, 10)},
		{"MOR_DEVICE_ID", strconv.FormatInt(c.DeviceID, 10)},
		{"MOR_DST", dst},
		{"MOR_LOCALIZED_DST", localized},
		{"MOR_ACTIVECALL_ID", strconv.FormatInt(activeID, 10)},
		{"MOR_BILL", ur.encode()},
		{"MOR_DIAL_COUNT", strconv.Itoa(len(routes))},
	}
	vars = append(vars, didVars(d.DID)...)
	if d.DID != nil {
		// Passed on to every channel a DID call rings through mor_local (the phone's steps, a ring
		// group's phones): MOR_BILLING skips the local-call record (this call is already billed as a
		// DID call), MOR_CALL_FROM_DID makes a busy or offline phone send busy / congestion back.
		vars = append(vars, [2]string{"__MOR_BILLING", "1"}, [2]string{"__MOR_CALL_FROM_DID", "1"})
	}
	for i, r := range routes {
		n := strconv.Itoa(i + 1)
		vars = append(vars,
			[2]string{"MOR_DIAL_" + n, r.DialString},
			[2]string{"MOR_PROV_" + n, strconv.FormatInt(r.ProviderID, 10)},
			[2]string{"MOR_PBILL_" + n, r.Bill.encode()},
			[2]string{"MOR_TIMEOUT_" + n, strconv.Itoa(r.Timeout)},
			[2]string{"MOR_MAXSEC_" + n, strconv.Itoa(r.MaxSecs)},
			[2]string{"MOR_NEXT_ON_" + n, r.NextOn})
	}
	for _, v := range vars {
		if err := s.set(v[0], v[1]); err != nil {
			return err
		}
	}
	names := make([]string, len(routes))
	for i, r := range routes {
		names[i] = r.ProviderName
		if d.DID != nil {
			names[i] = r.DialString
		}
	}
	e.logf("route %s dev=%d user=%d dst=%s -> %s lcr=%d rate=%g limit=%ds providers=[%s] in %s (decide %s, insert %s)",
		s.env["agi_uniqueid"], c.DeviceID, c.UserID, dst, localized, lcrID, ur.RateDefault(), d.Timeout,
		strings.Join(names, ", "), time.Since(start), tDecide, tInsert-tDecide)
	return nil
}
