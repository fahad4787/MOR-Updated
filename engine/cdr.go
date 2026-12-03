package main

// "cdr": called from the dial plan's hangup handler. Writes one row into `calls` in the same
// format as the old app_mor and removes the call from `activecalls`.
// Day 3: times, status, provider and user. Prices are filled in by the billing step (day 4).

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

	_, err := e.db.Exec(`INSERT INTO calls (calldate, clid, src, dst, duration, billsec, disposition, accountcode,
	        uniqueid, src_device_id, dst_device_id, provider_id, provider_rate, provider_billsec, provider_price,
	        user_id, user_rate, user_billsec, user_price, reseller_id, reseller_rate, reseller_billsec, reseller_price,
	        prefix, callertype, hangupcause, server_id, localized_dst, channel, originator_ip, terminator_ip,
	        real_duration, real_billsec, did_billsec, dst_user_id)
	        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, 0, ?, 0, ?, 0, ?, 0, ?, 0, 0, 0, '', 'Outside', ?, ?, ?, ?, ?, ?, ?, ?, 0, 0)`,
		start.Format("2006-01-02 15:04:05"), clid, src, dst, duration, billsec, disposition(dialStatus), strconv.FormatInt(deviceID, 10),
		uniqueid, deviceID, providerID, billsec, userID, billsec, resellerID,
		hgc, e.serverID, localized, channel, origIP, termIP, realDuration, realBillsec)
	if err != nil {
		return err
	}
	if activeID > 0 {
		if _, err := e.db.Exec("DELETE FROM activecalls WHERE id = ?", activeID); err != nil {
			return err
		}
	}
	e.logf("cdr %s dev=%d dst=%s %s hgc=%d duration=%.3fs billsec=%.3fs provider=%d",
		uniqueid, deviceID, dst, disposition(dialStatus), hgc, realDuration, realBillsec, providerID)
	return nil
}
