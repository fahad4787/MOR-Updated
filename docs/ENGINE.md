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
   - lists the LCR's active providers that have a rate for the number, cheapest first, applies each
     provider's own number rules, and builds the dial strings. Providers dearer than the user's rate
     are skipped unless the user allows loss calls (code 224 if that leaves none);
   - refuses with 204 when no provider can take the call;
   - adds a row to `activecalls` (with the user's rate) and returns everything as `MOR_*` channel variables.
4. The dial plan tries the providers in order, each with the call time limit (Dial `S()` option). It
   moves to the next one only on the failures that provider is set to fail over on (for example
   CHANUNAVAIL or CONGESTION). When a provider answers, `AGI(.../answer)` marks the active call as answered.
5. When the call ends, the hang-up handler calls `AGI(.../cdr)`. The engine (`engine/cdr.go`), in one
   database transaction, writes the `calls` row with user and provider rate, billed seconds and price,
   takes the price off the user's balance, adds the provider's price to the provider's balance, and
   deletes the `activecalls` row.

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

Run them with `docker compose exec engine mor-engine ...`. A full test call: `scripts/test-call.sh [number] [talk_ms] [balance]`.

## Checked

- Live test call through Asterisk with a SIPp phone and a SIPp provider: answered and refused
  (204) calls both land in `calls` and on the Last calls page.
- 50,000 real answered calls replayed: same localised number and first-choice provider in all of them.
- Every per-call query uses an index (see `docs/PERFORMANCE.md`).

## Not ported yet

| Item | When |
|---|---|
| Retail ("user") tariffs: none in use on this server, so not ported | When needed |
| Frozen balance while a call rings (old `min_frozen` / `frozen_time`); the per-second balance check covers the same risk | Before going live, if wanted |
| Old "70 s for ringing" safety cut on the time limit (not needed: the new limit starts at answer) | — |
| Connection fee in the loss-call check (only per-minute rates are compared) | After the prototype |
| Active calls left behind if Asterisk crashes mid-call (old system has a cleanup job) | Before going live |
| Incoming calls from providers to DIDs | After the prototype |
| PBX features: extensions between phones, feature codes (*52, *97 …), voicemail, IVR, queues | After the prototype |
| LCR order by percent / priority (only price order is done), source-number provider rules | After the prototype |
| Calls-per-second limits (per-user and per-phone call limits are done) | Later; the load test (2026-12-04) showed the switch itself handles 100 calls/s |
| G.729 codec (needs a licence-free codec module) | After the prototype |
| Phone registration status written back to `devices` (web interface shows online/offline) | After the prototype |
| NAT settings for a public server IP (now set for local Docker only) | Before going live |
| Live tests of provider fail-over, caller hang-up while ringing (241), unknown phone | Next test round |
