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
   - applies the location rules (cut/add prefixes) to get the localised number;
   - lists the LCR's active providers that have a rate for the number, cheapest first, applies each
     provider's own number rules, and builds the dial strings;
   - refuses with 204 when no provider can take the call;
   - adds a row to `activecalls` and returns everything as `MOR_*` channel variables.
4. The dial plan tries the providers in order. It moves to the next one only on the failures that
   provider is set to fail over on (for example CHANUNAVAIL or CONGESTION).
5. When the call ends, the hang-up handler calls `AGI(.../cdr)`. The engine (`engine/cdr.go`) writes
   the `calls` row (call history) and deletes the `activecalls` row.

The engine also rebuilds Asterisk's PJSIP config from the `devices` table every 10 seconds
(`engine/pjsip.go`) and reloads PJSIP only when something changed.

## Commands

| Command | What |
|---|---|
| `mor-engine serve` | Normal mode (FastAGI + PJSIP config sync) |
| `mor-engine gen-pjsip` | Write the PJSIP config once |
| `mor-engine bench-route <device_id> <number> [n]` | Time the routing decision, no call made |
| `mor-engine check-routes [n]` | Replay the last n answered old calls and compare with the old choices (totals only) |

Run them with `docker compose exec engine mor-engine ...`. A full test call: `scripts/test-call.sh [number] [talk_ms]`.

## Checked

- Live test call through Asterisk with a SIPp phone and a SIPp provider: answered and refused
  (204) calls both land in `calls` and on the Last calls page.
- 50,000 real answered calls replayed: same localised number and first-choice provider in all of them.
- Every per-call query uses an index (see `docs/PERFORMANCE.md`).

## Not ported yet

| Item | When |
|---|---|
| Prices: user and provider rate, charging the balance, balance check, call time limit | Day 4 |
| Incoming calls from providers to DIDs | After the prototype |
| PBX features: extensions between phones, feature codes (*52, *97 …), voicemail, IVR, queues | After the prototype |
| LCR order by percent / priority (only price order is done), source-number provider rules | After the prototype |
| Per-user call limits and calls-per-second limits | With Day 4 or the load test |
| G.729 codec (needs a licence-free codec module) | After the prototype |
| Phone registration status written back to `devices` (web interface shows online/offline) | After the prototype |
| NAT settings for a public server IP (now set for local Docker only) | Before going live |
| Live tests of provider fail-over, caller hang-up while ringing (241), unknown phone | Next test round |
