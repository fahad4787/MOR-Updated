package main

// Incoming calls to DIDs (phone numbers we own). A provider sends a call to one of our numbers, or a
// customer dials one; the engine finds the DID, checks it, and rings the owner's phone or ring group.
// Rules from the old data (calls with did_id, 2024) and the old rerate tool (mor_cdr_rerate.c):
//   - the DID owner pays the "owner" DID rate (did_price), unless the owner is the caller;
//   - a customer who calls a DID pays the "incoming" rate (did_inc_price; 0 on this server);
//   - the DID provider's "provider" rate is only recorded (did_prov_price, negative = our cost);
//   - user_price and provider_price stay 0, user/provider/did billed seconds = talk time.

import (
	"database/sql"
	"fmt"
	"log"
	"math"
	"strconv"
	"strings"
	"time"
)

const (
	hgcDIDOwnerLowBalance = 213
	hgcDIDCallLimit       = 219
	hgcDIDFree            = 226
	hgcDIDReserved        = 229
	hgcDIDOwnerBlocked    = 237
)

type didInfo struct {
	ID                   int64
	Number, Status       string
	OwnerID              int64
	DeviceID, DialplanID int64
	ProviderID           int64
	CallLimit            int
	OwnerBlocked         bool
	OwnerAvail           float64
	OwnerUnlimited       bool
	OwnerExch            float64
	Owner, Inc, Prov     billRate // DID rates; Owner is zero when the caller owns the DID
	OwnerPays            bool
}

// lookupDID finds a DID by its number (index did_index).
func (e *engine) lookupDID(number string) (*didInfo, error) {
	if number == "" {
		return nil, nil
	}
	di := &didInfo{}
	var blocked, unlimited int
	err := e.stmtDID.QueryRow(number).Scan(&di.ID, &di.Number, &di.Status, &di.OwnerID, &di.DeviceID, &di.DialplanID,
		&di.ProviderID, &di.CallLimit, &blocked, &di.OwnerAvail, &unlimited, &di.OwnerExch)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	di.OwnerBlocked, di.OwnerUnlimited = blocked == 1, unlimited == 1
	return di, nil
}

// didRates loads the DID's owner, incoming and provider rates for this day type and time
// (a WD/FD row wins over an "all days" row).
func (e *engine) didRates(di *didInfo, now time.Time, dayType string) error {
	rows, err := e.stmtDIDRates.Query(di.ID, dayType, now.Format("15:04:05"))
	if err != nil {
		return err
	}
	defer rows.Close()
	seen := map[string]bool{}
	for rows.Next() {
		var typ string
		var b billRate
		if err := rows.Scan(&typ, &b.Rate, &b.CF, &b.Inc, &b.Min); err != nil {
			return err
		}
		if seen[typ] {
			continue
		}
		seen[typ] = true
		b.Exch = 1
		switch typ {
		case "owner":
			b.Exch = di.OwnerExch // only the owner price is converted (old rerate tool)
			di.Owner = b
		case "incoming":
			di.Inc = b
		case "provider":
			di.Prov = b
		}
	}
	return rows.Err()
}

// endpointName: the PJSIP endpoint of a device, as written by pjsip.go.
func endpointName(name string) string {
	n := confValue(name)
	if n == "" || strings.ContainsAny(n, "[]") {
		return ""
	}
	return n
}

// localRingTimeout: ring time of a DID call sent through mor_local. The phone's own steps stop
// ringing at the phone's ring time and then go on to voicemail or a forward, which can ring again,
// so the outer limit only has to stop a call that never ends ringing.
const localRingTimeout = 600

// localDial: ring an extension through its steps in mor_local ("/n": keep the Local channel, so
// the caller hears the real answer and hangup).
func localDial(ext string) string { return "Local/" + ext + "@mor_local/n" }

// didRoutes: what to ring. A device, or a ring group (dial plan of type "ringgroup").
// Ring groups as the old web app wrote them to the dial plan (models/ringgroup.rb, extlines rows):
// "linear" rings the phones one after another (by priority), each for the group's full time;
// every other strategy rings all phones at once. Each phone also stops at its own ring time
// (old mor_local: Dial(SIP/<phone>,<device timeout>) inside each ring group leg).
func (e *engine) didRoutes(di *didInfo) ([]route, string, error) {
	if di.DeviceID > 0 {
		var name, ext string
		var timeout int
		err := e.db.QueryRow("SELECT name, IFNULL(extension,''), IFNULL(timeout,60) FROM devices WHERE id = ?", di.DeviceID).Scan(&name, &ext, &timeout)
		if err == sql.ErrNoRows {
			return nil, "DID device does not exist", nil
		}
		if err != nil {
			return nil, "", err
		}
		if ext != "" && e.hasLocalExten(ext) {
			// Through the phone's own steps in mor_local, as the old server did: its call flow
			// (forward, voicemail when busy / no answer / offline) applies to DID calls too.
			return []route{{DialString: localDial(ext), Timeout: localRingTimeout}}, "", nil
		}
		ep := endpointName(name)
		if ep == "" {
			return nil, "DID device has no usable name", nil
		}
		return []route{{DialString: "PJSIP/" + ep, Timeout: timeout}}, "", nil
	}
	var dptype, data1, data2 string
	err := e.db.QueryRow("SELECT IFNULL(dptype,''), IFNULL(data1,''), IFNULL(data2,'') FROM dialplans WHERE id = ?", di.DialplanID).Scan(&dptype, &data1, &data2)
	if err == sql.ErrNoRows {
		return nil, "DID dial plan does not exist", nil
	}
	if err != nil {
		return nil, "", err
	}
	if dptype != "ringgroup" {
		return nil, fmt.Sprintf("dial plan type %q not ported yet", dptype), nil
	}
	if data2 != "" && e.hasLocalExten(data2) {
		// The ring group's own steps in mor_local (written by the web app): they ring each phone
		// through that phone's steps, so each phone's call flow applies.
		return []route{{DialString: localDial(data2), Timeout: localRingTimeout}}, "", nil
	}
	var timeout int
	var strategy string
	err = e.db.QueryRow("SELECT IFNULL(timeout,60), IFNULL(strategy,'ringall') FROM ringgroups WHERE id = ?", atoi64(data1)).Scan(&timeout, &strategy)
	if err == sql.ErrNoRows {
		return nil, "ring group does not exist", nil
	}
	if err != nil {
		return nil, "", err
	}
	if timeout <= 0 {
		timeout = 60
	}
	rows, err := e.db.Query(`SELECT dv.name, IFNULL(dv.timeout,60) FROM ringgroups_devices rd JOIN devices dv ON dv.id = rd.device_id
	      WHERE rd.ringgroup_id = ? ORDER BY rd.priority, rd.id`, atoi64(data1))
	if err != nil {
		return nil, "", err
	}
	defer rows.Close()
	var eps []string
	var times []int
	for rows.Next() {
		var name string
		var devTimeout int
		if err := rows.Scan(&name, &devTimeout); err != nil {
			return nil, "", err
		}
		if ep := endpointName(name); ep != "" {
			eps = append(eps, "PJSIP/"+ep)
			if devTimeout <= 0 || devTimeout > timeout {
				devTimeout = timeout
			}
			times = append(times, devTimeout)
		}
	}
	if err := rows.Err(); err != nil {
		return nil, "", err
	}
	if len(eps) == 0 {
		return nil, "ring group has no phones", nil
	}
	if strategy != "linear" {
		return []route{{DialString: strings.Join(eps, "&"), Timeout: timeout}}, "", nil
	}
	out := make([]route, len(eps))
	for i, ep := range eps {
		out[i] = route{DialString: ep, Timeout: times[i], NextOn: "CHANUNAVAIL-CONGESTION-NOANSWER-BUSY"}
	}
	return out, "", nil
}

// decideDID: the call is for one of our DIDs. c is the caller (a customer, or a provider's device
// with user id -1).
func (e *engine) decideDID(d *decision, c *caller, di *didInfo, now time.Time, replay bool) (*decision, error) {
	d.DID = di
	d.Localized = di.Number
	d.UserRate = &billRate{Exch: 1}
	switch {
	case di.Status != "active":
		return d.refuse(hgcDIDFree, "DID is free")
	case di.DeviceID <= 0 && di.DialplanID <= 0:
		return d.refuse(hgcDIDReserved, "DID is reserved (no device or dial plan)")
	case di.OwnerBlocked:
		return d.refuse(hgcDIDOwnerBlocked, "DID owner is blocked")
	}
	if err := e.didRates(di, now, e.dayType(now)); err != nil {
		return nil, err
	}
	di.OwnerPays = c.UserID != di.OwnerID
	if !di.OwnerPays {
		di.Owner = billRate{Exch: 1}
	}
	inc := di.Inc
	d.UserRate = &inc

	d.Timeout = e.globalTimeout
	if !replay {
		if di.CallLimit > 0 {
			var n int
			if err := e.stmtDIDActive.QueryRow(di.ID).Scan(&n); err != nil {
				return nil, err
			}
			if n >= di.CallLimit {
				return d.refuse(hgcDIDCallLimit, fmt.Sprintf("DID call limit %d reached", di.CallLimit))
			}
		}
		// The owner pays: the call may last only as long as the owner's money.
		if di.OwnerPays && (di.Owner.Rate > 0 || di.Owner.CF > 0) && !di.OwnerUnlimited {
			// minus what the owner's calls in progress (own calls and DID calls) cost so far
			var n int
			var spent float64
			if err := e.stmtUserActive.QueryRow(di.OwnerID, di.OwnerID).Scan(&n, &spent); err != nil {
				return nil, err
			}
			di.OwnerAvail -= spent
			if di.OwnerAvail <= 0 {
				return d.refuse(hgcDIDOwnerLowBalance, "low balance for DID owner")
			}
			t := callTimeLimit(di.OwnerAvail, &di.Owner, e.globalTimeout)
			if t == 0 {
				return d.refuse(hgcDIDOwnerLowBalance, "DID owner's balance too low for the shortest billable call")
			}
			d.Timeout = min(d.Timeout, t)
		}
		// A customer calling a DID pays the incoming rate (0 on this server).
		if c.UserID > 0 && (inc.Rate > 0 || inc.CF > 0) && !c.unlimited() {
			avail := c.Balance - c.Frozen - d.Spent
			if c.Postpaid {
				avail += c.Credit
			}
			if avail <= 0 {
				return d.refuse(hgcLowBalance, fmt.Sprintf("low balance (%.4f)", avail))
			}
			t := callTimeLimit(avail, &inc, e.globalTimeout)
			if t == 0 {
				return d.refuse(hgcBalanceTooShort, "balance too low for the shortest billable call")
			}
			d.Timeout = min(d.Timeout, t)
		}
	}
	if c.UserID > 0 && c.DevMaxTimeout > 0 && c.DevMaxTimeout < d.Timeout {
		d.Timeout = c.DevMaxTimeout
	}
	routes, why, err := e.didRoutes(di)
	if err != nil {
		return nil, err
	}
	if len(routes) == 0 {
		return d.refuse(hgcNoProviders, why)
	}
	for i := range routes {
		routes[i].MaxSecs = d.Timeout
		if routes[i].NextOn == "" {
			routes[i].NextOn = "-"
		}
	}
	d.Routes = routes
	return d, nil
}

// didVars: dial plan variables for the "cdr" step (empty for calls that are not to a DID).
func didVars(di *didInfo) [][2]string {
	if di == nil {
		return nil
	}
	owner := ""
	if di.OwnerPays {
		owner = di.Owner.encode()
	}
	return [][2]string{
		{"MOR_DID_ID", strconv.FormatInt(di.ID, 10)},
		{"MOR_DST_USER_ID", strconv.FormatInt(di.OwnerID, 10)},
		{"MOR_DST_DEVICE_ID", strconv.FormatInt(di.DeviceID, 10)},
		{"MOR_DID_PROV_ID", strconv.FormatInt(di.ProviderID, 10)},
		{"MOR_DIDBILL", owner},
		{"MOR_DIDIBILL", di.Inc.encode()},
		{"MOR_DIDPBILL", di.Prov.encode()},
	}
}

// checkDID: replay old answered DID calls (since 2024-10-05, when today's DID rates were set) through
// the same decision as a live call and compare DID, owner, provider and the three DID prices.
func (e *engine) checkDID(n int) {
	rows, err := e.db.Query(`SELECT c.id, c.src_device_id, c.dst, c.calldate, c.billsec, c.did_id, c.dst_user_id,
	        IFNULL(c.did_provider_id,0), IFNULL(c.did_price,0), IFNULL(c.did_inc_price,0), IFNULL(c.did_prov_price,0),
	        c.did_owner_billsec, c.did_prov_billsec
	      FROM calls c
	      WHERE c.did_id > 0 AND c.did_id < 900000 AND c.disposition = 'ANSWERED' AND c.calldate >= '2024-10-05'
	      ORDER BY c.id DESC LIMIT ?`, n)
	if err != nil {
		log.Fatal(err)
	}
	type rec struct {
		id, dev, didID, owner, prov int64
		dst                         string
		when                        time.Time
		billsec                     int
		price, incPrice, provPrice  float64
		ownerBS, provBS             sql.NullInt64
	}
	var recs []rec
	for rows.Next() {
		var r rec
		if err := rows.Scan(&r.id, &r.dev, &r.dst, &r.when, &r.billsec, &r.didID, &r.owner, &r.prov, &r.price, &r.incPrice,
			&r.provPrice, &r.ownerBS, &r.provBS); err != nil {
			log.Fatal(err)
		}
		r.dst = strings.TrimPrefix(r.dst, "+")
		recs = append(recs, r)
	}
	rows.Close()

	near := func(a, b float64) bool { return math.Abs(a-b) < 1e-9 }
	var total, found, didOK, ownerOK, provOK, priceOK, incOK, provPriceOK, ownerBSOK, provBSOK int
	bad := 0
	t0 := time.Now()
	for _, r := range recs {
		total++
		d, err := e.decide(r.dev, r.dst, r.when, true)
		if err != nil {
			log.Fatal(err)
		}
		di := d.DID
		if di == nil {
			if bad < 5 {
				log.Printf("call %d: not seen as a DID call (%s)", r.id, d.FailWhy)
				bad++
			}
			continue
		}
		found++
		ok := func(c bool, n *int) bool {
			if c {
				*n++
			}
			return c
		}
		all := ok(di.ID == r.didID, &didOK)
		all = ok(di.OwnerID == r.owner, &ownerOK) && all
		all = ok(di.ProviderID == r.prov, &provOK) && all
		var price float64
		var ownerBS sql.NullInt64
		if di.OwnerPays {
			b := billable(r.billsec, di.Owner.Inc, di.Owner.Min)
			price, ownerBS = round6(di.Owner.price(b)), sql.NullInt64{Int64: int64(b), Valid: true}
		}
		all = ok(near(price, r.price), &priceOK) && all
		all = ok(near(round6(di.Inc.price(billable(r.billsec, di.Inc.Inc, di.Inc.Min)))*b2f(di.OwnerPays), r.incPrice), &incOK) && all
		pb := billable(r.billsec, di.Prov.Inc, di.Prov.Min)
		all = ok(near(round6(di.Prov.price(pb)), r.provPrice), &provPriceOK) && all
		all = ok(ownerBS == r.ownerBS, &ownerBSOK) && all
		all = ok(r.provBS.Valid && int(r.provBS.Int64) == pb, &provBSOK) && all
		if !all && bad < 5 {
			bad++
			log.Printf("call %d: did %d/%d owner %d/%d prov %d/%d price %.6f/%.6f inc %.6f/%.6f prov_price %.6f/%.6f (new/old)",
				r.id, di.ID, r.didID, di.OwnerID, r.owner, di.ProviderID, r.prov, price, r.price,
				di.Inc.price(billable(r.billsec, di.Inc.Inc, di.Inc.Min)), r.incPrice, di.Prov.price(pb), r.provPrice)
		}
	}
	pct := func(a int) string {
		return fmt.Sprintf("%d/%d (%.1f%%)", a, total, 100*float64(a)/float64(max(total, 1)))
	}
	fmt.Printf("old answered DID calls checked: %d in %s\n", total, time.Since(t0).Round(time.Millisecond))
	fmt.Printf("  seen as DID call:    %s\n", pct(found))
	fmt.Printf("  same DID:            %s\n", pct(didOK))
	fmt.Printf("  same DID owner:      %s\n", pct(ownerOK))
	fmt.Printf("  same DID provider:   %s\n", pct(provOK))
	fmt.Printf("  owner price:         %s\n", pct(priceOK))
	fmt.Printf("  incoming price:      %s\n", pct(incOK))
	fmt.Printf("  provider price:      %s\n", pct(provPriceOK))
	fmt.Printf("  owner billed secs:   %s\n", pct(ownerBSOK))
	fmt.Printf("  provider billed secs:%s\n", " "+pct(provBSOK))

	// Every active DID today: what would a provider's call to it ring? (dry run, nothing is dialled)
	var provDev int64
	_ = e.db.QueryRow("SELECT id FROM devices WHERE user_id = -1 ORDER BY id LIMIT 1").Scan(&provDev)
	drows, err := e.db.Query("SELECT did FROM dids WHERE status = 'active' AND id < 900000")
	if err != nil {
		log.Fatal(err)
	}
	var nums []string
	for drows.Next() {
		var n string
		_ = drows.Scan(&n)
		nums = append(nums, n)
	}
	drows.Close()
	outcome := map[string]int{}
	for _, n := range nums {
		d, err := e.decide(provDev, n, time.Now(), true)
		if err != nil {
			log.Fatal(err)
		}
		switch {
		case d.FailCode != 0:
			outcome[fmt.Sprintf("refused %d: %s", d.FailCode, d.FailWhy)]++
		case len(d.Routes) == 1 && strings.Contains(d.Routes[0].DialString, "&"):
			outcome["rings a ring group, all phones at once"]++
		case len(d.Routes) > 1:
			outcome["rings a ring group, one phone after another"]++
		default:
			outcome["rings one device"]++
		}
	}
	fmt.Printf("active DIDs today: %d (call from a provider, dry run)\n", len(nums))
	for k, v := range outcome {
		fmt.Printf("  %-60s %d\n", k, v)
	}
}

func b2f(b bool) float64 {
	if b {
		return 1
	}
	return 0
}

// Outgoing calls must not pay for a DID lookup: the engine keeps the active DID numbers in memory
// (about 200) and only asks the database when the dialled number is one of them. A DID added in
// the web interface is picked up within a few seconds.
func (e *engine) loadDIDNumbers() {
	rows, err := e.db.Query("SELECT did FROM dids WHERE status = 'active'")
	if err != nil {
		e.logf("DID numbers: %v", err)
		return
	}
	defer rows.Close()
	m := map[string]struct{}{}
	for rows.Next() {
		var n string
		if rows.Scan(&n) == nil {
			m[n] = struct{}{}
		}
	}
	if rows.Err() == nil {
		e.didNums.Store(&m)
	}
}

func (e *engine) didLoop(period time.Duration) {
	for range time.Tick(period) {
		e.loadDIDNumbers()
	}
}

// maybeDID: could this number be an active DID? Always true when the list is not loaded
// (check commands), so the database decides.
func (e *engine) maybeDID(number string) bool {
	m := e.didNums.Load()
	if m == nil {
		return true
	}
	_, ok := (*m)[number]
	return ok
}
