# Call engine (`engine/`)

The old server made its call decisions in `app_mor.so`, a closed Asterisk module (source never
shipped). The new engine does the same job as a small Go program that Asterisk asks over FastAGI
(port 4573). It reads and writes the same MOR tables, so the web interface works unchanged.

## How a call flows

1. A phone or IP trunk sends a call to Asterisk. PJSIP finds the device (by login for phones, by IP
   for trunks) and puts the call in context `mor_local` (`asterisk/extensions.conf`).
2. `mor_local` hands the call to `mor`, which asks the engine: `AGI(agi://engine:4573/route)`.
3. The engine (`engine/route.go`, function `decide`):
   - finds the device's user, owner, location, LCR and tariff; refuses blocked users (201) and
     unknown callers (200);
   - applies the location rules (cut/add prefixes) to get the localised number. A rule can also switch
     the call to another tariff and LCR: on this server each customer dials their own code (for example
     `99666…`), and the rule picks the tariff (mostly "MT PREMIUM", 0.065/min) and LCR for that code;
   - checks the user's call limit and the phone's call limit (codes 220, 221);
   - finds the user's rate for the number (longest matching prefix, `effective_from`, day type);
     refuses with 203 (no rate) or 260 (blocked destination);
   - works out the call time limit from the balance: (balance − frozen balance − what the user's
     other calls have cost so far) ÷ rate, rounded down to the rate's increment. Refuses with 211
     (no money), 212 (money used by the user's other calls) or 210 (not enough for the minimum time).
     Postpaid users also get their credit; credit −1 means no limit;
   - picks the LCR: the user's (or the location rule's), switched to another LCR while one of its
     active time periods applies (hours, weekdays, days, months; kept in memory, re-read every 3 s);
   - lists the LCR's active providers that have a rate for the number, in the LCR's order (by
     priority, or cheapest first for "price" LCRs; only the first one when the LCR has "no fail-over"),
     applies each provider's own number rules, and builds the dial strings. Providers dearer than the user's rate
     are skipped unless the user allows loss calls (code 224 if that leaves none);
   - refuses with 204 when no provider can take the call;
   - adds a row to `activecalls` (with the user's rate) and returns everything as `MOR_*` channel variables.
4. The dial plan tries the providers in order, each with the call time limit (Dial `S()` option). It
   moves to the next one only on the failures that provider is set to fail over on: always "not
   reachable" and "congestion" (for example a 503), plus "no answer" and "busy" when the provider
   has those options on. If the caller hangs up while it rings, the call ends there (cause 241). When a provider answers, `AGI(.../answer)` marks the active call as answered.
5. When the call ends, the hang-up handler calls `AGI(.../cdr)`. The engine (`engine/cdr.go`), in one
   database transaction, writes the `calls` row with user and provider rate, billed seconds and price,
   takes the price off the user's balance, adds the provider's price to the provider's balance, and
   deletes the `activecalls` row. The call's length counts from when the caller dialled, across
   all providers tried.
6. Once a minute the engine asks Asterisk (AMI) which calls are really up and removes `activecalls`
   rows older than a minute whose call is gone (after an Asterisk crash, or when the engine was down
   at hang-up). Otherwise they would block the call limits. Such a call gets no `calls` row and no
   charge, as in the old system. The old system had no automatic clean-up (its page hid rows older
   than 2 hours; an admin could empty the list).

## Calls to our numbers (DIDs)

A DID is one of the company's phone numbers. A call to it comes from a provider (whose device has
user −1), or from a customer who dials it. The engine (`engine/did.go`):

- finds the DID by number. Only a provider's call to a known DID is accepted (else 200). A customer's
  call goes to the DID only when the DID is active; otherwise it routes out as a normal call;
- refuses with the old codes: 226 (DID is free), 229 (reserved: no phone and no dial plan),
  237 (owner blocked), 219 (DID call limit reached), 213 (owner has no money for the owner rate);
- rings the DID's phone, or its ring group, the same way as the old server: "linear" rings the
  phones one after another (by priority), each for the ring group's full time; every other
  strategy rings all phones at once. A phone never rings longer than its own timeout;
- limits the call to what the owner's balance pays for, like an outgoing call.

Prices, the same as the old engine (checked on all 1,636 answered DID calls since 2024-10-05, when
today's DID rates were set):

- the DID **owner** pays the DID's "owner" rate (`did_price`), except when the owner makes the call;
- a customer who calls a DID pays its "incoming" rate (`did_inc_price`, 0 for every DID here);
- the "provider" rate is the DID's cost, only recorded (`did_prov_price`, negative); the DID
  provider's balance is not changed (old behaviour, kept by the owner's decision of 2026-12-04);
- each is billed in its own increment steps; prices are stored rounded to 6 decimals (as before);
- `user_price` and `provider_price` stay 0 on DID calls.

The engine keeps the list of active DID numbers in memory (refreshed every 3 s), so outgoing calls
need no extra database query. A DID added in the web interface works within 3 seconds.

## Prices

Same rules as the old engine, checked against the last 100,000 real answered calls (see `docs/PERFORMANCE.md`):

- billed seconds = 0 for an unanswered call, else the talk time rounded up to the rate's increment,
  and at least the rate's minimum time;
- price = rate × billed seconds ÷ 60 + connection fee, converted to the default currency.

Every second the engine adds up what each user's answered calls have cost so far. When that reaches
the user's balance, it hangs up all of that user's calls (old engine: "User used all his funds!
Killing all his other active calls"). This is what stops a user who runs many calls at once from going
far below zero.

The engine also rebuilds Asterisk's PJSIP config from the `devices` table every 10 seconds
(`engine/pjsip.go`) and reloads PJSIP only when something changed.

## Commands

| Command | What |
|---|---|
| `mor-engine serve` | Normal mode (FastAGI + PJSIP config sync) |
| `mor-engine gen-pjsip` | Write the PJSIP config once |
| `mor-engine bench-route <device_id> <number> [n]` | Time the routing decision, no call made |
| `mor-engine check-routes [n]` | Replay the last n answered old calls and compare with the old choices (totals only) |
| `mor-engine check-billing [n]` | Re-price the last n answered old calls and compare rate, billed seconds and price with the old ones |
| `mor-engine check-billing-all [workers]` | Re-price every old call (outgoing and DID) and write each difference to the local table `billing_check_results` (recreated each run) |
| `mor-engine check-did [n]` | Re-price old answered DID calls, compare with the old prices, and dry-run every active DID |
| `mor-engine cleanup` | Remove active calls that Asterisk no longer has (also runs every minute in `serve`) |

Run them with `docker compose exec engine mor-engine ...`. A full test call: `scripts/test-call.sh [number] [talk_ms] [balance]`.
A DID test call: `scripts/test-did-call.sh [answer|free|reserved|blocked|lowbalance|limit|customer|ownerspent|ownercut|ringgroup|ringall]`.
Provider failures and hang-ups: `scripts/test-failover.sh [failover|nofailover|noanswer|cancel|unknown|timeperiod|all]`.

## Checked

- Live test call through Asterisk with a SIPp phone and a SIPp provider: answered and refused
  (204) calls both land in `calls` and on the Last calls page.
- 50,000 real answered calls replayed: same localised number and first-choice provider in all of them.
- Every per-call query uses an index (see `docs/PERFORMANCE.md`).
- DID calls (2026-12-04): the pretend provider calls a test DID, the engine rings the owner's test
  device, which answers; owner charged the right price. Each refusal (226, 229, 237, 213, 219) and a
  customer calling a DID were tested live. All 195 active real DIDs route (168 to a phone, 27 to a
  ring group).
- Provider failures (2026-12-04, `scripts/test-failover.sh all`): first provider answers 503 → the
  second answers and is billed; with "no fail-over" the call fails (cause 34); first provider rings
  5 s with "no answer = failed" → the second answers, call length 8 s; caller hangs up while it rings
  → NO ANSWER, cause 241, no charge; a provider calling a number that is not ours → cause 200; a
  phone with no account → rejected by Asterisk before the engine. LCR time period active now → the
  other LCR is used; moved to another weekday → the normal one. No active calls left after any test.
- Before-go-live items (2026-12-05): a DID owner who already has running calls is refused (213)
  when those calls have used up the balance (`ownerspent`); a DID call is hung up by the
  per-second balance check when the owner's money runs out during the call (`ownercut`, cut at
  11.6 s, billed normally). Ring group "linear": the offline phone fails, the next phone rings
  for its own 30 s and answers; "ring all": both phones rung at once (`ringgroup`, `ringall`).
  Public address settings: Asterisk shows the same transport and RTP settings as before.
- Crash (2026-12-04): Asterisk killed (`docker kill`) during a call → its active call was removed
  82 s later by the clean-up; a real call 69 s long and a fresh row were kept.

## Phone system features (PBX)

- **Calls between phones**: `mor_local` holds each phone's dial plan steps (the `extlines` table,
  written by the web app as before; the engine reloads them into Asterisk every 10 s). A call to
  another phone's extension is not billed; it is written to `calls_local` ("Local calls").
- **Calls to our numbers** ring a phone through its own steps (`Local/<ext>@mor_local`) when it has
  any, so its call flows apply: forward, voicemail when busy / offline / no answer. A ring group
  with its own steps (old field `data2`) rings through them too. The engine marks such calls
  (`MOR_BILLING`, `MOR_CALL_FROM_DID`) so only the DID call is billed, not a local call.
- **Forwarding** is billed as in the old records: the forwarded leg is a normal outgoing call of the
  forwarding phone (its user, its tariff), with no DID on it; the DID call has its own row.
- **Feature codes** (`engine/pbx.go`): `*72/*73` forward all calls on/off, `*52/*53` forward on no
  answer / failure, `*90/*91` forward on busy, `*97` own voicemail, `*89` any voicemail box.
  Same rows and prompts as the old `mor_feature_codes` helper; "off" deletes the rows.
- **Voicemail by email** (2026-12-07): a new message is emailed with the recording attached (old
  `attach=yes`) to the box's email address, with the old server's email text, signed with
  `VOICEMAIL_FROM_NAME`; sender `VOICEMAIL_FROM_EMAIL`. Asterisk hands the email to
  `docker/asterisk/mor-sendmail` (msmtp), which uses the same account (`MOR_SMTP_*` in `.env`) and
  the same `MOR_MAIL_MODE` as the web app: `file` saves it in `web/tmp/mail`, `test` sends only to
  `MOR_MAIL_TEST_TO`, `smtp` sends. Each send is logged in the Asterisk container log
  (`smtpstatus=250` = accepted). 230 of the 257 boxes have an email address.
  Checked: a voicemail to test box 900001 (Gmail) arrived via Gmail (250 OK, 100 KB with the
  recording); a voicemail to 900003 (other address) and a mixed Gmail + customer email were saved
  as files; a failed send is logged and leaves no temporary file.

## Deliberate differences from the old system

- Calls from unknown addresses: the old server let them into the dial plan and logged them with
  cause 200 (4,720 in Oct 2024, all from unknown IPs, likely SIP scanners). Now Asterisk rejects
  them before the engine, so they are not in call history. Owner's decision, 2026-12-04: keep refusing.

## Not ported yet

| Item | When |
|---|---|
| Retail ("user") tariffs: none in use on this server, so not ported | When needed |
| Reseller pricing: no resellers on this server (no reseller users, no reseller prices on 1.6 million calls since 2024-09) | When needed |
| Frozen balance while a call rings (old `min_frozen` / `frozen_time`); the per-second balance check covers the same risk | Before going live, if wanted |
| Old "70 s for ringing" safety cut on the time limit (not needed: the new limit starts at answer) | — |
| Connection fee in the loss-call check (only per-minute rates are compared) | After the prototype |
| IVR menus, queues, "quick forward DIDs": not used on the old server (1 IVR attached to nothing, 0 queues, 1 quick forward on an inactive DID) | Skipped by the owner, 2026-12-05 (`docs/SKIPPED.md`) |
| LCR order by percent (load sharing; no LCR uses it), source-number provider rules | After the prototype |
| Calls-per-second limits (per-user and per-phone call limits are done) | Later; the load test (2026-12-04) showed the switch itself handles 100 calls/s |
| G.729 codec (needs a licence-free codec module) | After the prototype |
| Public server address: set `SIP_PUBLIC_ADDRESS` (the server's public IP or name), `SIP_LOCAL_NETS` (the server's own networks) and `RTP_PORTS` (e.g. `10000-20000`, open in the firewall) in the engine's settings; the engine writes them into Asterisk's config at start. A change needs an Asterisk restart. The old server had its public IP directly, so it needed none | At go-live (settings only) |
