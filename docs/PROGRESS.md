# Progress

## Status key

| Status | Meaning |
|---|---|
| ✅ Done | Finished and checked |
| 🟡 Needs your check | Finished, but needs something only you can do (a real call, the live server) |
| 🔵 In progress | Being worked on |
| ⏳ Pending | Not started |
| ⛔ Blocked | Waiting on something (reason in notes) |

## Prototype

| # | Step | Status | Notes |
|---|---|---|---|
| 0 | Project setup (folder, CLAUDE.md, plan, safety settings) | ✅ Done | |
| 1 | Docker setup + MySQL 8 + import `mordb.sql` | ✅ Done | MySQL 8.4 on port 3307. Import takes 2 min 47 s; all 177 tables, 418 indexes and 3 triggers match |
| 2 | Feature list from the database (`docs/FEATURES.md`) | ✅ Done | Also old peak load in `docs/PERFORMANCE.md`: 274 calls at once, 26 new calls per second |
| 3 | Rails app copied to `web/` and upgraded to Rails 7.2 | 🟡 Needs your check | Starts on Ruby 3.3 + Rails 7.2; login, main, users, devices, tariffs, last calls load with real data in under 1 s. Please log in at http://localhost:3000 and click around (password: `MOR_TEST_ADMIN_PASSWORD` in `.env`, local copy only) |
| 4 | Asterisk + PJSIP, softphone call works | ✅ Done | Asterisk 24.0 LTS + PJSIP in Docker, new call engine `engine/` routes calls. Owner's softphone on the Mac registered, called out through the pretend provider (33 s), and the call shows on Last calls |
| 5 | Simple call engine (balance, rate, limit, charge) | ✅ Done | Calls are priced, charged and limited by balance; prices match 100,000 of 100,000 old calls; decision about 3 ms (target under 100 ms). Details in `docs/ENGINE.md` |

## After the prototype (Part 2 of `docs/PLAN.md`)

| # | Step | Status | Notes |
|---|---|---|---|
| 4 | Load test | ✅ Done | Calls: 578 at once and 50 new calls per second with no failures (targets 550 and 50); also 4× the old peak. Web: users and devices lists now 0.3–0.75 s while 50 calls/s run (target 1 s; were 1.2–2.4 s) |

## Waiting on the owner

- Which add-ons are still wanted? Calling cards, call shop, callback, resellers, SMS and recordings are
  switched on but have no data (see `docs/FEATURES.md`).
- Optional: turn off automatic updates in Docker Desktop (Settings → Software updates). An update
  restarted Docker in the middle of the first import.
- Company logo: the setting `Logo_Picture` points to `logo/6060.jpeg`, but the file is `6060.jpg`
  (same on the old server, so the logo is missing there too). Fix the setting, or leave it?

## Log

- 2026-12-03: Project created.
- 2026-12-03: Added 8 skills (copied from the Whatsapp Clone project): systematic-debugging,
  verification-before-completion, incremental-implementation, planning-and-task-breakdown, tdd,
  source-driven-development, security-and-hardening, karpathy-guidelines. Disk now 55 GB free.
- 2026-12-03: Day 1. MySQL 8.4 container running; old database imported (first try was cut off when
  Docker Desktop updated itself; wiped and imported again, 2 min 47 s). Checked: 177 tables, 418
  indexes, 3 triggers, no import errors. Wrote `docs/FEATURES.md` (what the server really uses:
  wholesale termination, LCR, DIDs, subscriptions, PBX, invoices) and `docs/PERFORMANCE.md` (old
  peak: 274 concurrent calls, 26 calls per second; targets 550 and 50). Disk 51 GB free.
- 2026-12-03: Day 2. Old web app copied to `web/` and upgraded from Rails 4.1 to Rails 7.2 on Ruby 3.3,
  running in Docker on http://localhost:3000. Kept old behaviour with small compatibility files in
  `web/config/initializers/` (`legacy_*.rb`: mass-assignment rules, old `limit("offset, count")`,
  skip-callback rules) instead of editing hundreds of files. Other fixes: Ruby 3 keyword arguments, stricter
  YAML in locale files, MySQL 8.4 replica-status names, old date formatting (`to_s(:db)` → `to_fs`),
  missing images falling back to `public/images`. Faster users list (526 → 328 queries, 0.65 s).
  Checked: login works; 6 pages return real data with no server errors; login page has no browser
  errors except the logo (see "Waiting on the owner"). Not checked yet: the logged-in pages in a real
  browser (console errors, layout), and all other screens. Payment gateways (2Checkout, Moneybookers)
  are not ported yet; they are switched off on the old server.
- 2026-12-03: Day 2 browser test (Chrome, logged in as admin). Opened with real data and no browser
  console errors: dashboard, users list, user edit, devices list, device edit, tariffs, last calls
  (search by date shows calls; newest call in the copy is 2024-10-20). Fixed on the way: old
  `sanitize` call used in 69 places (Last calls search crashed), and three tables whose column names
  clash with Rails (`readonly` in IVR sound files/voices, `delete` in voicemail boxes; user edit
  crashed). All 177 database models now load. Still open: the Elasticsearch banner and "Total calls: 0"
  (see "Waiting on the owner"); one model (provider deviations) to look at; other screens not opened yet.
- 2026-12-03: New scripts: `scripts/set-test-admin.sh` (sets a local-only admin password in the Docker
  DB, from `.env`) and `scripts/smoke-pages.sh` (logs in and times the main pages).
- 2026-12-03: Statistics now come straight from MySQL (owner's choice; Elasticsearch is no longer needed).
  The 17 report modules are unchanged: a translator (`web/lib/elasticsearch/es_mysql.rb`) turns their
  old Elasticsearch questions into SQL on the `calls` table. The red "Cannot connect to Elasticsearch"
  banner is gone; the dashboard's "ES Sync Status" shows 100 %. Checked against plain SQL: Profit,
  Last calls totals, Calls per day and hang-up causes match exactly (15 Oct 2024 in the admin's Bogota
  time: 22,994 calls, 14,713 answered, revenue 332.5805). Opened in Chrome with no console errors:
  dashboard, Last calls, Profit, Calls per day, System stats. Speed: one day of statistics is well
  under 1 s; month-long ranges take 1–8 s (see `docs/PERFORMANCE.md`). Not checked yet: the other
  statistics pages in the browser, and invoices (they call the old `/usr/local/mor/mor_invoices`
  program, which is not in the copy).
- 2026-12-03: Last calls page faster. Each of the 100 rows used to look up its device, DID, provider,
  user, destination and several settings separately (about 1,100 database questions per page). Now
  each kind is loaded once for the whole page (68 questions). One day loads in 0.25–0.47 s in
  production mode (was over 2 s in development mode, now under 0.9 s). Checked: the page HTML is
  exactly the same as before on 3 test pages; Chrome shows 100 rows and no errors. Not checked: logged
  in as a reseller or accountant (only admin was tested; the code path is the same).
- 2026-12-03: Received the old server's `/usr` and `/root` (`reference/mor2nd/`). Found: Asterisk 1.8.32.8;
  the call engine `app_mor.so` (compiled only, no source; it contains 159 database queries we can read);
  all 51 programs in `/usr/local/mor`, including `mor_invoices`; and C source code for the invoice
  program and every AGI helper. Missing: the call engine's source `app_mor.c` (Kolmisoft never shipped it),
  so the new call engine is written from its behaviour, its queries and the dial plan, as planned.
- 2026-12-03: Owner: `root/mornew-db.sql` is not needed; the new system will start with its own new data.
  The old `mordb.sql` copy stays only as test data, to check billing and speed against real calls.
- 2026-12-03: Owner asked to be reminded about the frontend when everything else is done: decide then
  whether to modernise the old 2012-era interface. Details and options in `docs/PLAN.md` (Part 2, step 5).
- 2026-12-03: Day 3. Asterisk 24.0.0 LTS (built from source, PJSIP, `chan_sip` gone) and a new call
  engine (`engine/`, a small Go program) run in Docker next to MySQL and the web app. The engine
  replaces the closed `app_mor.so`: when a phone dials, it finds the caller, applies the location
  rules (number rewriting), picks the providers from the user's LCR in price order with fail-over, and
  writes the call into call history when it ends. It also builds Asterisk's phone and provider list
  from the `devices` table every 10 seconds, so a device edited in the web interface works within
  seconds, like before. Details and what is still missing: `docs/ENGINE.md`.
  Checked: a test phone (SIPp) registered with username and password, called 37060000001 through a
  pretend provider, talked 3 s and hung up: the `calls` row is ANSWERED with the right user, device,
  provider and duration, the active call was cleared, and Chrome shows it on Last calls (no console
  errors). A number with no route (4930123456) is refused with MOR's code 204 and also shows. Replayed
  50,000 real answered calls from the old database through the new routing: same rewritten number,
  same first-choice provider in 50,000 of 50,000. Routing decision: 2.5 ms median (target: well under
  100 ms). Prices are still 0 (Day 4). Not checked yet: a real softphone (see "Waiting on the owner"),
  provider fail-over in a live call, caller hanging up while ringing, an unknown phone calling.
  New: `scripts/test-call.sh`, test data `db/fixtures/test_call_setup.sql` (ids 900001+), index script
  `db/migrations/001_engine_indexes.sql` (applied automatically by `scripts/import-dump.sh`).
- 2026-12-03: Owner: no need to change the old server's database password (shown once by mistake on
  Day 3). The old server and its database are only used for testing and will be deleted at the end.
- 2026-12-03: Owner tested a real softphone on the Mac: registered as `test_phone`, called 37060000001,
  talked 33 s. Checked in the database: `calls` row ANSWERED (16), 33 s, right user, device and
  provider; no active call left behind; shown on Last calls. The caller name on Last calls is the name
  set in the softphone, because the test device has no caller ID of its own.
  The routing step took 65 ms on this first call after a quiet spell (2.5 ms median when warm); to be
  looked at on Day 4.
- 2026-12-04: Day 4. The call engine now does the money side, like the old one:
  - finds the user's rate, works out how long the call may last from the balance, cuts the call off at
    that time, and at hang-up takes the price off the user's balance and adds the provider's cost to
    the provider (all in one database step, so a crash cannot charge half a call);
  - refuses calls with the old codes: no money (211), money already used by the user's other calls
    (212), too little for the minimum time (210), no rate (203), blocked destination (260), user or
    phone call limit reached (220, 221), every provider dearer than the user's rate (224);
  - every second, adds up what each user's running calls cost and hangs up all their calls when the
    balance is used up (same as the old engine).
  Found on the way: each customer dials their own code (for example `99666…`), and the old number
  rule for that code also picks the tariff. That is why most customers paid 0.065 per minute (tariff
  "MT PREMIUM") although their own tariff says 0.069. The new engine now does the same.
  Checked: the last 100,000 real answered calls re-priced: rate, billed seconds and price the same as
  the old system in all 100,000, for both the customer and the provider. 50,000 calls replayed through
  routing: all the same. Live test calls: 4 s call charged 0.001333 at 0.02/min; balance 0.001 call cut
  at 3 s and charged exactly 0.001; balance 0 refused (211); two calls at once on balance 0.002 both hung
  up at 3.8 s by the balance check (balance ended at −0.0007, like the old server's slightly negative
  balances); refused calls keep their user and number in call history. Decision time 3 ms median, 14 ms
  for a whole call setup step right after a restart.
  Not done (listed in `docs/ENGINE.md`): holding money while a call rings (the old "frozen balance";
  the per-second check covers the same risk), retail tariffs (none in use), cleaning up active calls
  after an Asterisk crash (needed before going live). Not checked: a real softphone call with the new
  prices (the SIPp test phone was used).
- 2026-12-04: Load test (`scripts/load-test.sh`). 50 test phones call through Asterisk and the new
  engine to a pretend provider, with full password check, routing, balance check, call history and
  charging on every call. Everything runs on this Mac.
  - Old peak (26 new calls per second, 274 at once): 1,560 of 1,560 calls answered.
  - Target (50 per second, 578 at once): 3,000 of 3,000. The engine's routing step took 13 ms
    (median), 24 ms for the slowest 1 in 100 (target: well under 100 ms).
  - Same, with all phones belonging to one customer: 3,000 of 3,000, balance correct.
  - 4× the old peak (100 per second, 1,177 at once): 4,000 of 4,000. Setup gets slower (136 ms for
    the slowest 1 in 20) because the laptop runs out of CPU.
  - Every run: balances went down by exactly the sum of the call prices; no calls left hanging.
  - Found: Asterisk only had 100 audio ports in the local setup (enough for about 25 calls). The load
    test uses its own wider range (`docker/loadtest/`). The real server needs 10000–20000, as noted
    in `asterisk/rtp.conf`.
  - Found: while 50 calls per second run on the same laptop, the users list and devices list pages
    take 1.2–2.4 s instead of 0.6–0.7 s (target 1 s). Other pages stay fast. Fixed, see next entry.
  Not tested: audio (the pretend provider sends none), a real provider, and a separate server
  (all numbers are from one laptop running everything at once). Details in `docs/PERFORMANCE.md`.
- 2026-12-04: Users list and devices list made lighter. They rebuilt the same icons, words and
  settings on each of their 100 rows, and the devices list asked the database 3 extra questions per row.
  Now each is done once per page. The pages look exactly the same (the HTML is byte-for-byte equal).
  - Users list: 370–550 ms → 180–225 ms to build; 327 → 29 database queries.
  - Devices list: 380–520 ms → 140–265 ms; 391 → 23 queries.
  - While 50 calls per second run: users 0.60–0.74 s (was 1.31–1.45 s), devices 0.31–0.50 s (was
    1.22–2.40 s). Target 1 s: met. All 3,000 calls in that run went through.
  - Checked in Chrome: both pages show 100 rows, no console errors.
  - The icon and translation speed-ups apply to every page, not just these two.
