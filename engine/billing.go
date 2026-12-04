package main

// Billing (day 4): the user's rate, the balance check before a call, the call time limit, the
// price of a finished call, and the running balance check that hangs up calls when a user's
// money runs out. Rules taken from the old app_mor and checked against the old `calls` table
// (`mor-engine check-billing`, see docs/ENGINE.md).

import (
	"database/sql"
	"fmt"
	"log"
	"math"
	"strconv"
	"strings"
	"time"
)

// billRate is one matched rate (user or provider side), as in the tariff.
type billRate struct {
	Prefix  string
	Rate    float64 // per minute, in the tariff's currency
	CF      float64 // connection fee, tariff currency
	Inc     int     // billing increment in seconds
	Min     int     // minimal billed time in seconds
	Exch    float64 // tariff currency per 1 unit of the default currency
	Blocked bool
}

func (b billRate) exch() float64 {
	if b.Exch > 0 {
		return b.Exch
	}
	return 1
}

// RateDefault: per-minute rate in the default currency (what calls.user_rate holds).
func (b billRate) RateDefault() float64 { return b.Rate / b.exch() }

// billable: old MOR billed seconds. 0 stays 0, else rounded up to the increment, at least min_time.
// Checked: user_billsec and provider_billsec of 300,000 old calls follow this rule.
func billable(billsec, inc, min int) int {
	if billsec <= 0 {
		return 0
	}
	if inc < 1 {
		inc = 1
	}
	b := (billsec + inc - 1) / inc * inc
	if b < min {
		b = min
	}
	return b
}

// price of billedSec seconds in the default currency: rate x billed / 60 + connection fee.
func (b billRate) price(billedSec int) float64 {
	if billedSec <= 0 {
		return 0
	}
	return (b.Rate*float64(billedSec)/60 + b.CF) / b.exch()
}

// encode/parseBillRate carry a rate through the dial plan to the "cdr" step.
func (b billRate) encode() string {
	return strings.Join([]string{
		strconv.FormatFloat(b.Rate, 'g', -1, 64), strconv.FormatFloat(b.CF, 'g', -1, 64),
		strconv.Itoa(b.Inc), strconv.Itoa(b.Min), strconv.FormatFloat(b.Exch, 'g', -1, 64), b.Prefix}, "|")
}

func parseBillRate(s string) (billRate, bool) {
	p := strings.Split(s, "|")
	if len(p) != 6 {
		return billRate{}, false
	}
	var b billRate
	var err error
	if b.Rate, err = strconv.ParseFloat(p[0], 64); err != nil {
		return billRate{}, false
	}
	b.CF, _ = strconv.ParseFloat(p[1], 64)
	b.Inc, _ = strconv.Atoi(p[2])
	b.Min, _ = strconv.Atoi(p[3])
	b.Exch, _ = strconv.ParseFloat(p[4], 64)
	b.Prefix = p[5]
	return b, true
}

// userRate: the user's wholesale rate for the number. Old app_mor query: longest prefix in the
// user's tariff, rate details for the day type and time, newest effective_from.
func (e *engine) userRate(tariffID int64, number string, now time.Time, dayType string) (*billRate, error) {
	if tariffID <= 0 || number == "" {
		return nil, nil
	}
	prefixes := prefixesOf(number)
	q := `SELECT r.prefix, rd.rate, IFNULL(rd.increment_s,1), IFNULL(rd.min_time,0), IFNULL(rd.connection_fee,0),
	        IFNULL(rd.blocked,0), IFNULL(cur.exchange_rate,1)
	      FROM rates r
	      JOIN ratedetails rd ON rd.rate_id = r.id AND (rd.daytype = ? OR rd.daytype = '')
	                         AND ? BETWEEN rd.start_time AND rd.end_time
	      JOIN tariffs t ON t.id = r.tariff_id
	      LEFT JOIN currencies cur ON cur.name = t.currency
	      WHERE r.tariff_id = ? AND r.prefix IN (?` + strings.Repeat(",?", len(prefixes)-1) + `)
	        AND (r.effective_from <= ? OR r.effective_from IS NULL)
	      ORDER BY LENGTH(r.prefix) DESC, r.effective_from DESC LIMIT 1`
	args := append([]any{dayType, now.Format("15:04:05"), tariffID}, prefixes...)
	args = append(args, now.Format("2006-01-02 15:04:05"))
	var b billRate
	var blocked int
	err := e.db.QueryRow(q, args...).Scan(&b.Prefix, &b.Rate, &b.Inc, &b.Min, &b.CF, &blocked, &b.Exch)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	b.Blocked = blocked == 1
	return &b, nil
}

// callTimeLimit: longest the call may last (seconds after answer) with the money the user has.
// Old app_mor order: prepaid control -> increment -> minimal time -> global timeout -> device max.
// Returns 0 when the user cannot afford even the shortest billable call.
func callTimeLimit(avail float64, ur *billRate, global int) int {
	if ur.Rate <= 0 {
		if ur.CF/ur.exch() > avail {
			return 0
		}
		return global
	}
	secs := (avail*ur.exch() - ur.CF) / ur.Rate * 60
	if secs > float64(global) {
		return global
	}
	t := int(math.Floor(secs))
	if ur.Inc > 1 {
		t = t / ur.Inc * ur.Inc
	}
	if t < 1 || t < ur.Min {
		return 0
	}
	return t
}

// handleAnswer: "answer" AGI, run on the provider's channel when it answers. Marks the active
// call as talking (the balance check counts money from here) and records the answering provider.
func (e *engine) handleAnswer(s *agiSession) error {
	id := atoi64(s.arg(0))
	if id <= 0 {
		return nil
	}
	_, err := e.db.Exec("UPDATE activecalls SET answer_time = UTC_TIMESTAMP(), provider_id = ? WHERE id = ?", atoi64(s.arg(1)), id)
	return err
}

// balanceLoop: the old "balance check" (mor.conf balance_check_period = 1). Every period it adds
// up what each user's answered calls have cost so far; when that reaches the money the user has,
// all of the user's calls are hung up. Each call's own time limit already stops a single call;
// this stops several calls at once from spending the same money.
func (e *engine) balanceLoop(period time.Duration) {
	hungUp := map[string]time.Time{}
	for {
		time.Sleep(period)
		over, err := e.usersOverBalance()
		if err != nil {
			e.logf("balance check: %v", err)
			continue
		}
		now := time.Now()
		for k, t := range hungUp {
			if now.Sub(t) > time.Minute {
				delete(hungUp, k)
			}
		}
		for _, c := range over {
			if _, done := hungUp[c.uniqueid]; done {
				continue
			}
			hungUp[c.uniqueid] = now
			e.logf("balance check: user %d spent %.5f of %.5f, hanging up %s", c.userID, c.spent, c.avail, c.uniqueid)
			if err := amiCommand("channel request hangup " + c.channel); err != nil {
				e.logf("balance check hangup %s: %v", c.uniqueid, err)
			}
		}
	}
}

type overCall struct {
	userID            int64
	spent, avail      float64
	channel, uniqueid string
}

// usersOverBalance lists the active calls of users whose answered calls have used up their money.
// activecalls holds only the calls in progress (a few hundred at most), so a full scan is cheap.
func (e *engine) usersOverBalance() ([]overCall, error) {
	rows, err := e.db.Query(`SELECT u.id, S.spent, u.balance - u.frozen_balance + IF(u.postpaid = 1, u.credit, 0)
	      FROM (SELECT user_id, SUM(cost) AS spent FROM (
	              SELECT user_id, user_rate * GREATEST(TIMESTAMPDIFF(SECOND, answer_time, UTC_TIMESTAMP()), 0) / 60 AS cost
	              FROM activecalls WHERE server_id = ? AND answer_time IS NOT NULL AND user_rate > 0
	              UNION ALL -- the DID owner pays for calls to the owner's DIDs
	              SELECT dst_user_id, did_owner_rate * GREATEST(TIMESTAMPDIFF(SECOND, answer_time, UTC_TIMESTAMP()), 0) / 60
	              FROM activecalls WHERE server_id = ? AND answer_time IS NOT NULL AND did_owner_rate > 0) C
	            GROUP BY user_id) S
	      JOIN users u ON u.id = S.user_id
	      WHERE NOT (u.postpaid = 1 AND u.credit = -1)
	        AND S.spent >= u.balance - u.frozen_balance + IF(u.postpaid = 1, u.credit, 0)`, e.serverID, e.serverID)
	if err != nil {
		return nil, err
	}
	type u struct {
		id           int64
		spent, avail float64
	}
	var users []u
	for rows.Next() {
		var x u
		if err := rows.Scan(&x.id, &x.spent, &x.avail); err != nil {
			rows.Close()
			return nil, err
		}
		users = append(users, x)
	}
	rows.Close()
	var out []overCall
	for _, x := range users {
		// the user's own calls, and calls to the user's DIDs that the user pays for
		r, err := e.db.Query(`SELECT IFNULL(channel,''), IFNULL(uniqueid,'') FROM activecalls WHERE user_id = ?
		      UNION SELECT IFNULL(channel,''), IFNULL(uniqueid,'') FROM activecalls WHERE dst_user_id = ? AND did_owner_rate > 0`, x.id, x.id)
		if err != nil {
			return nil, err
		}
		for r.Next() {
			c := overCall{userID: x.id, spent: x.spent, avail: x.avail}
			if err := r.Scan(&c.channel, &c.uniqueid); err != nil {
				r.Close()
				return nil, err
			}
			if c.channel != "" {
				out = append(out, c)
			}
		}
		r.Close()
	}
	return out, nil
}

// providerRate: the provider's rate for a number (used by check-billing).
func (e *engine) providerRate(providerID int64, number string, when time.Time, dayType string) (*billRate, error) {
	prefixes := prefixesOf(number)
	q := `SELECT r.prefix, rd.rate, IFNULL(rd.increment_s,1), IFNULL(rd.min_time,0), IFNULL(rd.connection_fee,0),
	        IFNULL(rd.blocked,0), IFNULL(cur.exchange_rate,1)
	      FROM providers p JOIN tariffs t ON t.id = p.tariff_id
	      JOIN rates r ON r.tariff_id = t.id AND r.prefix IN (?` + strings.Repeat(",?", len(prefixes)-1) + `)
	                   AND (r.effective_from <= ? OR r.effective_from IS NULL)
	      JOIN ratedetails rd ON rd.rate_id = r.id AND (rd.daytype = ? OR rd.daytype = '')
	                   AND ? BETWEEN rd.start_time AND rd.end_time
	      LEFT JOIN currencies cur ON cur.name = t.currency
	      WHERE p.id = ? ORDER BY LENGTH(r.prefix) DESC, r.effective_from DESC LIMIT 1`
	args := append(prefixes, when.Format("2006-01-02 15:04:05"), dayType, when.Format("15:04:05"), providerID)
	var b billRate
	var blocked int
	err := e.db.QueryRow(q, args...).Scan(&b.Prefix, &b.Rate, &b.Inc, &b.Min, &b.CF, &blocked, &b.Exch)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	b.Blocked = blocked == 1
	return &b, err
}

// checkBilling recomputes old answered calls with the new billing rules and compares with what the
// old engine stored: billed seconds (increment / minimal time from today's tariffs), price from the
// stored rate, and the stored prefix. Prints totals only.
func (e *engine) checkBilling(n int) {
	rows, err := e.db.Query(`SELECT c.id, c.src_device_id, c.dst, IF(IFNULL(c.localized_dst,'') = '', c.dst, c.localized_dst), c.calldate,
	        c.billsec, c.user_rate, c.user_billsec, c.user_price, c.provider_id, c.provider_rate, c.provider_billsec,
	        c.provider_price, IFNULL(c.prefix,'')
	      FROM calls c
	      WHERE c.disposition = 'ANSWERED' AND c.provider_id > 0 AND c.user_id < 900000 AND c.dst <> ''
	      ORDER BY c.id DESC LIMIT ?`, n)
	if err != nil {
		log.Fatal(err)
	}
	type rec struct {
		id, dev, prov                int64
		dialed, dst, prefix          string
		when                         time.Time
		billsec, uBill, pBill        int
		uRate, uPrice, pRate, pPrice float64
	}
	var recs []rec
	for rows.Next() {
		var r rec
		if err := rows.Scan(&r.id, &r.dev, &r.dialed, &r.dst, &r.when, &r.billsec, &r.uRate, &r.uBill, &r.uPrice, &r.prov,
			&r.pRate, &r.pBill, &r.pPrice, &r.prefix); err != nil {
			log.Fatal(err)
		}
		r.dst = strings.TrimPrefix(r.dst, "+")
		r.dialed = strings.TrimPrefix(r.dialed, "+")
		recs = append(recs, r)
	}
	rows.Close()

	days := map[string]string{}
	var total, uFound, uBillOK, uPriceOK, uRateSame, uPfxOK, pFound, pBillOK, pPriceOK, pPfxOK int
	near := func(a, b float64) bool { return math.Abs(a-b) < 1e-9 }
	for _, r := range recs {
		total++
		day := r.when.Format("2006-01-02")
		if _, ok := days[day]; !ok {
			days[day] = e.dayType(r.when)
		}
		dt := days[day]
		// User rate through the same decision as a live call (location rules can change the tariff).
		d, err := e.decide(r.dev, r.dialed, r.when, true)
		if err != nil {
			log.Fatal(err)
		}
		if ur := d.UserRate; ur != nil {
			uFound++
			if ub := billable(r.billsec, ur.Inc, ur.Min); ub == r.uBill {
				uBillOK++
			}
			stored := billRate{Rate: r.uRate, CF: ur.CF / ur.exch(), Exch: 1}
			if near(stored.price(r.uBill), r.uPrice) {
				uPriceOK++
			}
			if near(ur.RateDefault(), r.uRate) {
				uRateSame++
			}
			if ur.Prefix == r.prefix {
				uPfxOK++
			}
		}
		if pr, err := e.providerRate(r.prov, r.dst, r.when, dt); err != nil {
			log.Fatal(err)
		} else if pr != nil {
			pFound++
			if billable(r.billsec, pr.Inc, pr.Min) == r.pBill {
				pBillOK++
			}
			stored := billRate{Rate: r.pRate, CF: pr.CF / pr.exch(), Exch: 1}
			if near(stored.price(r.pBill), r.pPrice) {
				pPriceOK++
			}
			if pr.Prefix == r.prefix {
				pPfxOK++
			}
		}
	}
	fmt.Printf("%d old answered calls\n", total)
	fmt.Printf("  user:     rate found %d, billed seconds same %d, price same %d, prefix same %d, today's rate = old rate %d\n",
		uFound, uBillOK, uPriceOK, uPfxOK, uRateSame)
	fmt.Printf("  provider: rate found %d, billed seconds same %d, price same %d, prefix same %d\n", pFound, pBillOK, pPriceOK, pPfxOK)
}
