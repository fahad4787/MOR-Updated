package main

// check-billing-all: the full billing check (plan Part 2 step 3). Every answered call the old
// server made is priced again by the new engine, using the same decision as a live call, and
// compared with what the old engine stored: user price, provider price and, for calls to our
// numbers, the DID prices. Each difference is saved in the local table billing_check_results
// (call id and old/new values only, no numbers or names) so it can be explained afterwards.
// Read-only on calls; runs on the local test copy.

import (
	"database/sql"
	"fmt"
	"log"
	"math"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const oldCallsMaxDate = "2024-10-21" // newest call of the old server in the copy; later rows are our own test calls

type bcDiff struct {
	callID           int64
	side, kind       string
	oldRate, newRate float64
	oldBill, newBill int
	oldPrice         float64
	newPrice         float64
	oldPfx, newPfx   string
}

type bcTotals struct {
	calls, didCalls, skipped           atomic.Int64
	uSame, pSame, dSame                atomic.Int64
	uOld, uNew, pOld, pNew, dOld, dNew atomicFloat
	userNoRate, provNoRate, notDID     atomic.Int64
}

type atomicFloat struct {
	mu sync.Mutex
	v  float64
}

func (a *atomicFloat) add(x float64) { a.mu.Lock(); a.v += x; a.mu.Unlock() }
func (a *atomicFloat) get() float64  { a.mu.Lock(); defer a.mu.Unlock(); return a.v }

func (e *engine) checkBillingAll(workers int) {
	if _, err := e.db.Exec(`DROP TABLE IF EXISTS billing_check_results`); err != nil {
		log.Fatal(err)
	}
	if _, err := e.db.Exec(`CREATE TABLE billing_check_results (
	      id BIGINT AUTO_INCREMENT PRIMARY KEY, call_id BIGINT NOT NULL, side VARCHAR(12) NOT NULL, kind VARCHAR(12) NOT NULL,
	      old_rate DECIMAL(30,15), new_rate DECIMAL(30,15), old_bill INT, new_bill INT,
	      old_price DECIMAL(30,15), new_price DECIMAL(30,15), old_prefix VARCHAR(60), new_prefix VARCHAR(60),
	      KEY (call_id), KEY (side, kind))`); err != nil {
		log.Fatal(err)
	}
	// All DID numbers (any status: old calls may have gone to a number that is off today), so
	// ordinary outgoing calls skip the DID lookup, as they do in the live service.
	if rows, err := e.db.Query("SELECT did FROM dids"); err == nil {
		m := map[string]struct{}{}
		for rows.Next() {
			var n string
			if rows.Scan(&n) == nil {
				m[n] = struct{}{}
			}
		}
		rows.Close()
		e.didNums.Store(&m)
	}
	var maxID int64
	if err := e.db.QueryRow("SELECT IFNULL(MAX(id),0) FROM calls WHERE calldate < ?", oldCallsMaxDate).Scan(&maxID); err != nil {
		log.Fatal(err)
	}
	const chunk = 5000
	jobs := make(chan int64)
	diffs := make(chan bcDiff, 1000)
	var t bcTotals
	var wg, wwg sync.WaitGroup
	t0 := time.Now()

	// one writer stores differences in batches
	wwg.Add(1)
	go func() {
		defer wwg.Done()
		var batch []bcDiff
		flush := func() {
			if len(batch) == 0 {
				return
			}
			q := "INSERT INTO billing_check_results (call_id, side, kind, old_rate, new_rate, old_bill, new_bill, old_price, new_price, old_prefix, new_prefix) VALUES " +
				strings.TrimSuffix(strings.Repeat("(?,?,?,?,?,?,?,?,?,?,?),", len(batch)), ",")
			args := make([]any, 0, len(batch)*11)
			for _, d := range batch {
				args = append(args, d.callID, d.side, d.kind, d.oldRate, d.newRate, d.oldBill, d.newBill, d.oldPrice, d.newPrice, d.oldPfx, d.newPfx)
			}
			if _, err := e.db.Exec(q, args...); err != nil {
				log.Fatal(err)
			}
			batch = batch[:0]
		}
		for d := range diffs {
			batch = append(batch, d)
			if len(batch) >= 500 {
				flush()
			}
		}
		flush()
	}()

	for w := 0; w < workers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			days := map[string]string{}
			for from := range jobs {
				e.billCheckChunk(from, from+chunk, days, &t, diffs)
			}
		}()
	}
	go func() {
		for {
			time.Sleep(30 * time.Second)
			n := t.calls.Load() + t.didCalls.Load() + t.skipped.Load()
			log.Printf("progress: %d calls, %s", n, time.Since(t0).Round(time.Second))
		}
	}()
	for from := int64(0); from <= maxID; from += chunk {
		jobs <- from
	}
	close(jobs)
	wg.Wait()
	close(diffs)
	wwg.Wait()

	pct := func(a, n int64) string { return fmt.Sprintf("%d/%d (%.3f%%)", a, n, 100*float64(a)/float64(max(n, 1))) }
	n, nd := t.calls.Load(), t.didCalls.Load()
	fmt.Printf("old answered calls checked: %d outgoing + %d to our numbers, %d skipped, in %s (%d workers)\n",
		n, nd, t.skipped.Load(), time.Since(t0).Round(time.Second), workers)
	fmt.Printf("  user price same:     %s   no user rate found: %d\n", pct(t.uSame.Load(), n), t.userNoRate.Load())
	fmt.Printf("  provider price same: %s   no provider rate found: %d\n", pct(t.pSame.Load(), n), t.provNoRate.Load())
	fmt.Printf("  DID prices same:     %s   not seen as a DID call: %d\n", pct(t.dSame.Load(), nd), t.notDID.Load())
	fmt.Printf("  totals old -> new: user %.6f -> %.6f, provider %.6f -> %.6f, DID %.6f -> %.6f\n",
		t.uOld.get(), t.uNew.get(), t.pOld.get(), t.pNew.get(), t.dOld.get(), t.dNew.get())
	fmt.Println("differences saved in table billing_check_results")
}

func (e *engine) billCheckChunk(from, to int64, days map[string]string, t *bcTotals, diffs chan<- bcDiff) {
	rows, err := e.db.Query(`SELECT c.id, c.src_device_id, c.dst, IF(IFNULL(c.localized_dst,'') = '', c.dst, c.localized_dst), c.calldate,
	        c.billsec, IFNULL(c.user_rate,0), IFNULL(c.user_billsec,0), IFNULL(c.user_price,0), IFNULL(c.provider_id,0),
	        IFNULL(c.provider_rate,0), IFNULL(c.provider_billsec,0), IFNULL(c.provider_price,0), IFNULL(c.prefix,''),
	        IFNULL(c.did_id,0), IFNULL(c.dst_user_id,0), IFNULL(c.did_provider_id,0), IFNULL(c.did_price,0),
	        IFNULL(c.did_inc_price,0), IFNULL(c.did_prov_price,0), c.user_id, c.did_owner_billsec, c.did_prov_billsec
	      FROM calls c
	      WHERE c.id >= ? AND c.id < ? AND c.calldate < ? AND c.disposition = 'ANSWERED'`, from, to, oldCallsMaxDate)
	if err != nil {
		log.Fatal(err)
	}
	type rec struct {
		id, dev, prov, didID, owner, didProv, userID int64
		dialed, dst, prefix                          string
		when                                         time.Time
		billsec, uBill, pBill                        int
		uRate, uPrice, pRate, pPrice                 float64
		didPrice, didInc, didProvPrice               float64
		ownerBS, provBS                              sql.NullInt64
	}
	var recs []rec
	for rows.Next() {
		var r rec
		if err := rows.Scan(&r.id, &r.dev, &r.dialed, &r.dst, &r.when, &r.billsec, &r.uRate, &r.uBill, &r.uPrice, &r.prov,
			&r.pRate, &r.pBill, &r.pPrice, &r.prefix, &r.didID, &r.owner, &r.didProv, &r.didPrice, &r.didInc, &r.didProvPrice,
			&r.userID, &r.ownerBS, &r.provBS); err != nil {
			log.Fatal(err)
		}
		r.dst = strings.TrimPrefix(r.dst, "+")
		r.dialed = strings.TrimPrefix(r.dialed, "+")
		recs = append(recs, r)
	}
	rows.Close()

	near := func(a, b float64) bool { return math.Abs(a-b) < 1e-9 }
	kindOf := func(oldR, newR float64, oldB, newB int, oldP, newP string) string {
		switch {
		case !near(oldR, newR):
			return "rate"
		case oldB != newB:
			return "billsec"
		case oldP != newP:
			return "prefix"
		}
		return "formula"
	}
	for _, r := range recs {
		if r.didID > 0 {
			if r.didID >= 900000 {
				t.skipped.Add(1)
				continue
			}
			t.didCalls.Add(1)
			d, err := e.decide(r.dev, r.dst, r.when, true)
			if err != nil {
				log.Fatal(err)
			}
			old := r.didPrice + r.didInc + r.didProvPrice
			t.dOld.add(old)
			di := d.DID
			if di == nil {
				t.notDID.Add(1)
				diffs <- bcDiff{callID: r.id, side: "did", kind: "not_did", oldPrice: old}
				continue
			}
			var price float64
			if di.OwnerPays {
				price = round6(di.Owner.price(billable(r.billsec, di.Owner.Inc, di.Owner.Min)))
			}
			inc := round6(di.Inc.price(billable(r.billsec, di.Inc.Inc, di.Inc.Min))) * b2f(di.OwnerPays)
			pb := billable(r.billsec, di.Prov.Inc, di.Prov.Min)
			prov := round6(di.Prov.price(pb))
			t.dNew.add(price + inc + prov)
			ok := true
			for _, x := range []struct {
				side     string
				old, new float64
			}{{"did_owner", r.didPrice, price}, {"did_inc", r.didInc, inc}, {"did_prov", r.didProvPrice, prov}} {
				if !near(x.old, x.new) {
					ok = false
					diffs <- bcDiff{callID: r.id, side: x.side, kind: "price", oldPrice: x.old, newPrice: x.new}
				}
			}
			if di.ID != r.didID || di.OwnerID != r.owner {
				ok = false
				diffs <- bcDiff{callID: r.id, side: "did", kind: "owner"}
			}
			if ok {
				t.dSame.Add(1)
			}
			continue
		}
		if r.prov <= 0 || r.userID >= 900000 || r.dst == "" {
			t.skipped.Add(1)
			if r.uPrice != 0 || r.pPrice != 0 {
				diffs <- bcDiff{callID: r.id, side: "skipped", kind: "priced", oldPrice: r.uPrice + r.pPrice}
			}
			continue
		}
		t.calls.Add(1)
		day := r.when.Format("2006-01-02")
		dt, ok := days[day]
		if !ok {
			dt = e.dayType(r.when)
			days[day] = dt
		}

		// user side: the same decision as a live call
		t.uOld.add(r.uPrice)
		d, err := e.decide(r.dev, r.dialed, r.when, true)
		if err != nil {
			log.Fatal(err)
		}
		if ur := d.UserRate; ur == nil {
			t.userNoRate.Add(1)
			diffs <- bcDiff{callID: r.id, side: "user", kind: "no_rate", oldRate: r.uRate, oldBill: r.uBill, oldPrice: r.uPrice, oldPfx: r.prefix,
				newPfx: d.FailWhy}
		} else {
			nb := billable(r.billsec, ur.Inc, ur.Min)
			np := ur.price(nb)
			t.uNew.add(np)
			if near(np, r.uPrice) {
				t.uSame.Add(1)
			} else {
				diffs <- bcDiff{r.id, "user", kindOf(r.uRate, ur.RateDefault(), r.uBill, nb, r.prefix, ur.Prefix),
					r.uRate, ur.RateDefault(), r.uBill, nb, r.uPrice, np, r.prefix, ur.Prefix}
			}
		}

		// provider side: the provider that carried the call
		t.pOld.add(r.pPrice)
		pr, err := e.providerRate(r.prov, r.dst, r.when, dt)
		if err != nil {
			log.Fatal(err)
		}
		if pr == nil {
			t.provNoRate.Add(1)
			diffs <- bcDiff{callID: r.id, side: "provider", kind: "no_rate", oldRate: r.pRate, oldBill: r.pBill, oldPrice: r.pPrice, oldPfx: r.prefix}
			continue
		}
		nb := billable(r.billsec, pr.Inc, pr.Min)
		np := pr.price(nb)
		t.pNew.add(np)
		if near(np, r.pPrice) {
			t.pSame.Add(1)
		} else {
			diffs <- bcDiff{r.id, "provider", kindOf(r.pRate, pr.RateDefault(), r.pBill, nb, r.prefix, pr.Prefix),
				r.pRate, pr.RateDefault(), r.pBill, nb, r.pPrice, np, r.prefix, pr.Prefix}
		}
	}
}
