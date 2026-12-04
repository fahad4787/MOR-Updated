package main

// "cdr": called from the dial plan's hangup handler. Writes one row into `calls` in the same
// format as the old app_mor, charges the user and the provider, and removes the call from
// `activecalls`, all in one database transaction.

import (
	"math"
	"strconv"
	"strings"
	"time"
)

const hgcCallerCancelled = 241 // "Local Caller canceled the call before call was answered"

func atoi64(s string) int64 { n, _ := strconv.ParseInt(strings.TrimSpace(s), 10, 64); return n }

// disposition maps Asterisk's DIALSTATUS to the old calls.disposition values.
func disposition(dialStatus string) string {
	switch dialStatus {
	case "ANSWER":
		return "ANSWERED"
	case "BUSY":
		return "BUSY"
	case "NOANSWER", "CANCEL":
		return "NO ANSWER"
	default:
		return "FAILED"
	}
}

func (e *engine) handleCDR(s *agiSession) error {
	end := time.Now().UTC()
	var (
		activeID      = atoi64(s.arg(0))
		userID        = atoi64(s.arg(1))
		ownerID       = atoi64(s.arg(2))
		deviceID      = atoi64(s.arg(3))
		dst           = s.arg(4)
		localized     = s.arg(5)
		providerID    = atoi64(s.arg(6))
		dialStatus    = s.arg(7)
		dialHGC       = atoi64(s.arg(8))
		answeredMS    = atoi64(s.arg(9))
		startEpoch, _ = strconv.ParseFloat(s.arg(10), 64)
		morHGC        = atoi64(s.arg(11))
		origIP        = s.arg(12)
		userBill, _   = parseBillRate(s.arg(13))
		provBill, _   = parseBillRate(s.arg(14))
		// DID calls (args 15-22): DID, its owner, the device rung, the DID provider, and the DID
		// owner / incoming / provider rates (owner rate empty when the owner made the call).
		didID          = atoi64(s.arg(15))
		dstUserID      = atoi64(s.arg(16))
		dstDeviceID    = atoi64(s.arg(17))
		didProvID      = atoi64(s.arg(18))
		didOwnerStr    = s.arg(19)
		didIncBill, _  = parseBillRate(s.arg(20))
		didProvBill, _ = parseBillRate(s.arg(21))
		dialedPeer     = s.arg(22)
	)
	clid, _ := s.get("${CALLERID(all)}")
	src, _ := s.get("${CALLERID(num)}")
	uniqueid := s.env["agi_uniqueid"]
	channel := s.env["agi_channel"]

	if deviceID == 0 {
		deviceID = atoi64(s.env["agi_accountcode"])
	}
	start := end
	if startEpoch > 0 {
		sec, frac := math.Modf(startEpoch)
		start = time.Unix(int64(sec), int64(frac*1e9)).UTC()
	}
	realDuration := end.Sub(start).Seconds()
	realBillsec := float64(answeredMS) / 1000
	if dialStatus != "ANSWER" {
		realBillsec = 0
	}
	duration := int(math.Ceil(realDuration))
	billsec := int(math.Ceil(realBillsec))

	hgc := dialHGC
	switch {
	case dialStatus == "" && morHGC > 0: // the engine refused the call before dialling
		hgc = morHGC
	case dialStatus == "CANCEL":
		hgc = hgcCallerCancelled
	case hgc == 0 && dialStatus == "ANSWER":
		hgc = 16
	}

	termIP := ""
	if providerID > 0 {
		_ = e.db.QueryRow("SELECT server_ip FROM providers WHERE id = ?", providerID).Scan(&termIP)
	}
	resellerID := int64(0)
	if ownerID > 0 {
		resellerID = ownerID
	}

	// Prices: billed seconds rounded up to the increment, at least the minimal time (old rule,
	// checked on 300,000 old calls); price = rate x billed seconds / 60 + connection fee.
	var uBill, pBill int
	var uPrice, pPrice, uRate, pRate float64
	if dialStatus == "ANSWER" {
		uBill = billable(billsec, userBill.Inc, userBill.Min)
		pBill = billable(billsec, provBill.Inc, provBill.Min)
		uPrice, pPrice = userBill.price(uBill), provBill.price(pBill)
	}
	if userBill.Exch > 0 {
		uRate = userBill.RateDefault()
	}
	if provBill.Exch > 0 {
		pRate = provBill.RateDefault()
	}

	// DID call: the owner pays the owner rate (not when the owner is the caller), the caller pays the
	// incoming rate, the provider rate is our cost and only recorded. user/provider prices stay 0.
	// Unanswered calls, and the owner's own calls, keep NULL in the per-rate billed seconds (old data).
	// Every old call (outgoing too) has did_billsec = billsec; outgoing calls have did_id 0 and NULL
	// per-rate billed seconds (checked on 407,000 old calls, October 2024).
	didBillsec := billsec
	var didPrice, didIncPrice, didProvPrice float64
	var didOwnerBS, didIncBS, didProvBS any // NULL
	if didID > 0 {
		uPrice, pPrice, uRate, pRate, uBill, pBill = 0, 0, 0, 0, billsec, billsec
		userBill.Prefix = ""
		if dstDeviceID == 0 && dialedPeer != "" {
			dstDeviceID = e.deviceByPeer(dialedPeer)
		}
		if dialStatus == "ANSWER" {
			b := billable(billsec, didProvBill.Inc, didProvBill.Min)
			didProvBS, didProvPrice = b, round6(didProvBill.price(b))
			if ownerBill, ok := parseBillRate(didOwnerStr); ok && didOwnerStr != "" {
				b := billable(billsec, ownerBill.Inc, ownerBill.Min)
				didOwnerBS, didPrice = b, round6(ownerBill.price(b))
				didIncBS = billsec
				didIncPrice = round6(didIncBill.price(billable(billsec, didIncBill.Inc, didIncBill.Min)))
			}
		}
	}

	tx, err := e.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	_, err = tx.Exec(`INSERT INTO calls (calldate, clid, src, dst, duration, billsec, disposition, accountcode,
	        uniqueid, src_device_id, dst_device_id, provider_id, provider_rate, provider_billsec, provider_price,
	        user_id, user_rate, user_billsec, user_price, reseller_id, reseller_rate, reseller_billsec, reseller_price,
	        prefix, callertype, hangupcause, server_id, localized_dst, channel, originator_ip, terminator_ip,
	        real_duration, real_billsec, did_billsec, dst_user_id,
	        did_id, did_provider_id, did_price, did_inc_price, did_prov_price, did_owner_billsec, did_inc_billsec, did_prov_billsec)
	        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0, 0, ?, 'Outside', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
	                ?, ?, ?, ?, ?, ?, ?, ?)`,
		start.Format("2006-01-02 15:04:05"), clid, src, dst, duration, billsec, disposition(dialStatus), strconv.FormatInt(deviceID, 10),
		uniqueid, deviceID, dstDeviceID, providerID, pRate, pBill, pPrice, userID, uRate, uBill, uPrice, resellerID,
		userBill.Prefix, hgc, e.serverID, localized, channel, origIP, termIP, realDuration, realBillsec, didBillsec, dstUserID,
		didID, didProvID, didPrice, didIncPrice, didProvPrice, didOwnerBS, didIncBS, didProvBS)
	if err != nil {
		return err
	}
	if uPrice != 0 && userID > 0 {
		if _, err := tx.Exec("UPDATE users SET balance = balance - ? WHERE id = ?", uPrice, userID); err != nil {
			return err
		}
	}
	if didPrice != 0 && dstUserID > 0 {
		if _, err := tx.Exec("UPDATE users SET balance = balance - ? WHERE id = ?", didPrice, dstUserID); err != nil {
			return err
		}
	}
	if didIncPrice != 0 && userID > 0 {
		if _, err := tx.Exec("UPDATE users SET balance = balance - ? WHERE id = ?", didIncPrice, userID); err != nil {
			return err
		}
	}
	if pPrice != 0 && providerID > 0 {
		if _, err := tx.Exec("UPDATE providers SET balance = balance + ? WHERE id = ?", pPrice, providerID); err != nil {
			return err
		}
	}
	if activeID > 0 {
		if _, err := tx.Exec("DELETE FROM activecalls WHERE id = ?", activeID); err != nil {
			return err
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	if didID > 0 {
		e.logf("cdr %s dev=%d did=%d owner=%d to_dev=%d %s hgc=%d billsec=%.3fs did_price=%.6f did_inc_price=%.6f did_prov_price=%.6f",
			uniqueid, deviceID, didID, dstUserID, dstDeviceID, disposition(dialStatus), hgc, realBillsec, didPrice, didIncPrice, didProvPrice)
		return nil
	}
	e.logf("cdr %s dev=%d dst=%s %s hgc=%d duration=%.3fs billsec=%.3fs provider=%d user_price=%.6f (%ds) provider_price=%.6f (%ds)",
		uniqueid, deviceID, dst, disposition(dialStatus), hgc, realDuration, realBillsec, providerID, uPrice, uBill, pPrice, pBill)
	return nil
}

// deviceByPeer: the device that answered a ring group call, from Asterisk's DIALEDPEERNAME
// ("PJSIP/<device name>-0000002a"). 0 when unknown.
func (e *engine) deviceByPeer(peer string) int64 {
	if rest, ok := strings.CutPrefix(peer, "Local/"); ok {
		// "Local/<extension>@mor_local-0000002a;1": the phone with that extension (none for a ring
		// group's own extension: 0, as the old server recorded most ring group calls).
		ext, _, _ := strings.Cut(rest, "@")
		var id int64
		_ = e.db.QueryRow("SELECT id FROM devices WHERE extension = ? LIMIT 1", ext).Scan(&id)
		return id
	}
	name := strings.TrimPrefix(peer, "PJSIP/")
	if i := strings.LastIndex(name, "-"); i > 0 {
		name = name[:i]
	}
	var id int64
	_ = e.db.QueryRow("SELECT id FROM devices WHERE name = ? LIMIT 1", name).Scan(&id)
	return id
}

// round6: the old engine stored DID prices rounded to 6 decimals (all 8,496 old answered DID calls).
func round6(x float64) float64 { return math.Round(x*1e6) / 1e6 }
