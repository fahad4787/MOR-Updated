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
| 1 | Full call engine | ✅ Done | Outgoing calls, calls to our numbers (DIDs), provider fail-over, caller hang-up, LCR priority order and time periods, clean-up after a crash. Prices same as old on 2,000 + 1,636 calls. Reseller pricing not needed (no resellers here). Smaller items left for later are listed in `docs/ENGINE.md` |
| 2 | All web screens and helper programs | ✅ Done | All 206 admin pages (3 clicks deep) open without errors, with real data; all 201 admin forms and 14 customer forms saved once with their own values, failures fixed (`scripts/check-forms.py`); no JavaScript errors on the main screens; every measured page under 1 s. Scheduled jobs, firewall, backup restore and invoice downloads built and tested (`docs/JOBS.md`); left for later (owner, 2026-12-05): the never-used period invoice program (after everything else) and "Invoice XLSX as PDF" (with the frontend update) |
| 3 | Billing check | ✅ Done | Every old call re-priced (1,502,336 outgoing + 8,496 DID calls). Provider price the same in 100%. Customer price the same in 99.36%; every difference comes from settings changed after the call (a number rule added on 2024-09-30, old dial codes moved, DID prices edited on 2024-09-27, DIDs given to other customers), not from the new engine |
| 4 | Load test | ✅ Done | Calls: 578 at once and 50 new calls per second with no failures (targets 550 and 50); also 4× the old peak. Web: users and devices lists now 0.3–0.75 s while 50 calls/s run (target 1 s; were 1.2–2.4 s) |
| 5 | UX pass (screens work, no browser errors) | 🔵 In progress | All 304 admin pages and 38 customer pages opened in a real browser (Chrome, `scripts/check-browser.mjs`): no JavaScript errors left on pages people use. Owner (2026-12-05): layout, phone size and accessibility wait for the planned new frontend; findings kept below. Frontend stays the same as the old one for now so the owner's boss can review it; modernising in place (plan A–E in `docs/PLAN.md`) comes after that |
| 6 | Phone system features (PBX) | ✅ Done | Calls between phones, voicemail, feature codes (*72, *52, *90 …), forwarding and voicemail on calls to our numbers, ring group steps. Tested with test calls. IVR menus and queues not built: not used on the old server. Voicemail by email waits for a mail program (go-live) |

## Waiting on the owner

- Optional: turn off automatic updates in Docker Desktop (Settings → Software updates). An update
  restarted Docker in the middle of the first import.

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
- 2026-12-04: Skipped add-ons. You decided not to rebuild calling cards, vouchers, call shop,
  callback, fax, old payment gateways, old phone types, conferences, map statistics, auto-dialer,
  SMS and resellers. The list with a short reason for each is in `docs/SKIPPED.md`.
- 2026-12-04: Calls to our numbers (DIDs). The new engine now takes calls that providers send to the
  company's numbers (about 17,000 in the old data) and rings the customer's phone or ring group.
  - Prices like before: the number's owner pays the owner rate (not for their own calls), the
    provider's cost is recorded. Checked on all 1,636 answered DID calls since 2024-10-05: every price
    is the same.
  - Refused like before, with the same codes: number not in use, no phone set, owner blocked, owner out
    of money, too many calls at once on the number.
  - Tested with real test calls (pretend provider → test number → test phone), each refusal, and a
    customer dialling one of our numbers. All 195 numbers in use today route correctly (dry run).
  - Outgoing calls: unchanged and no slower (2,000 of 2,000 the same; routing 3.55 ms before and after).
  - Not tested: a real provider and a real phone; ring groups only as a dry run (not a live call).
    Still to do (in `docs/ENGINE.md`): forward / voicemail when nobody answers (with the PBX work).
- 2026-12-04: You decided: on calls to our numbers the DID provider's balance stays untouched, as in
  the old system (the provider's cost is only recorded on the call).
- 2026-12-04: Call engine finished for now (Part 2, step 1).
  - Provider fail-over tested with real test calls (`scripts/test-failover.sh all`): when the first
    provider is down (503) the next one takes the call and is billed; a provider with "no fail-over"
    ends the call; a provider that rings without answer is skipped when it is set to; a caller who
    hangs up while it rings gets "NO ANSWER" and no charge (cause 241, as before).
  - LCR order by priority works, and LCR time periods (another LCR at certain hours or days) are
    supported. No LCR uses time periods today. Calls are no slower (A/B timing in `docs/PERFORMANCE.md`).
  - After an Asterisk crash, calls left in the "active calls" list are removed within about a minute
    (tested by killing Asterisk during a call). The old system had no automatic clean-up.
  - Two small differences from the old data were fixed: outgoing calls now store DID number 0 (not
    empty), and a call that tried several providers counts its length from when the caller dialled.
  - Checked again: 2,000 of 2,000 old calls get the same route and the same prices.
  - Not tested: real providers and real phones (only test phones in Docker).
- 2026-12-04: You decided: calls from unknown internet addresses (mostly robots scanning for open
  phone systems) stay refused at the door and are not written to call history. The old server logged
  them as failed calls.
- 2026-12-04: Company logo fixed. The setting pointed to `6060.jpeg`, but the file is `6060.jpg`, so
  no logo showed (old server too). The setting now uses the existing Teleformgenie logo
  (`db/migrations/004_logo_file.sql`, so a fresh import keeps it). Checked on the login page. The
  file is only 60 × 60 pixels; send a larger version if you have one, for the new look later.
- 2026-12-04: Part 2 step 2 started (all web screens).
  - Opened every admin page up to 3 clicks from the main menu (206 pages) with the real data. About
    40 pages crashed on the new Rails/Ruby; all are fixed (old code that the new versions no longer
    accept: sort orders, linked lists, show/hide on forms, text that cannot be changed).
  - Fixed while doing it: places where a web address could change the database query (SQL injection)
    on the tariff letter filter and the providers quick-change list.
  - Old calls page was 60 s, now 0.29 s: it asked Kolmisoft's servers for an archive we do not use.
    Tariff conversion hung over 90 s, now gives its own message after about 7 s.
  - No JavaScript errors in the browser on: main, users, devices, tariffs, rates, LCRs, LCR edit,
    providers, DIDs, last calls, settings, invoices, payments, call flow, services (type switch tested).
  - The crawler opened two links that change data (hide invoice, split DID rate); both were put back.
  - Scheduled jobs and helper programs of the old server: `docs/JOBS.md` (needed / maybe / not needed).
  - Not done yet: the jobs themselves, a check of every form by saving it, pages as a customer
    (not admin), `/locations/location_devices/1` (3.2 s), SMS sort page (SMS is skipped).
- 2026-12-04: Scheduled jobs built and tested on the copy of the real data (details in `docs/JOBS.md`).
  - Engine now also does: active calls graph data every minute, deleting not answered calls older
    than 45 days (hourly), and calling the web app's hourly, daily and monthly jobs on the old times.
  - Hourly, daily and monthly jobs all run without errors. Four old-code problems found and fixed
    on the way (one meant payments could not be saved at all on Rails 7).
  - Subscription charges match the old server: 273 of 274 charges of 1 Oct 2024 are the same to the
    cent; the other differences come from changes made after that day.
  - Automatic database backup works again (new backup program; 55 MB, about 1 min 40 s).
  - Safety on this Mac: emails are saved as files, never sent; nothing is sent to Kolmisoft;
    IP addresses are no longer sent to ip-adress.com / Google; currency rates are not asked from
    Kolmisoft. The test monthly run charged this month's subscriptions in the local copy only.
  - Not done yet: backup restore, invoice program, the "maybe" jobs (owner to decide).
- 2026-12-04: Firewall built and tested (details in `docs/JOBS.md`, "Firewall").
  - Same rules as the old server: at most 20 call attempts per second per address, device
    addresses never blocked, addresses from Settings -> Blocked IPs dropped. The 3 old blocked
    addresses are blocked again.
  - Blocked IPs page: Block and Unblock work again (Block gave an error page before the fix) and
    take effect within 15 seconds. Tested with real network packets on this Mac.
  - Not checked yet: on the real Ubuntu server (needs the live machine).
- 2026-12-04: Backup restore built and tested (details in `docs/JOBS.md`, "Backup restore").
  - Settings -> Backups -> Restore works again, same steps as before: the current database is
    saved first, then the backup is loaded. Takes about 4 minutes with the real data.
  - Safer than before: a missing or damaged file changes nothing, a restore that stops half-way is
    undone automatically, and two restores cannot run at once. Tested each case.
  - The page now asks a clear question before restoring, shows a "Restoring ..." note while it
    works, and says plainly when a restore did not happen (the old page said "Backup was not found").
  - Not done yet: invoice program, the "maybe" jobs (owner to decide).
- 2026-12-04: Invoices checked (details in `docs/JOBS.md`, "Invoices").
  - The old server only made invoices from manual payments; the period invoice program was never
    used. Manual payment invoices work exactly as before (tested: same number format and lines).
  - Invoice downloads were broken and now work: PDF, Excel, CSV, detailed and Caller ID PDFs,
    statement of account, and "all invoices as ZIP". PDFs keep the old layout (checked by eye).
  - Invoices list CSV is faster: 925 ms -> 240 ms, same file.
  - Not working yet: "Invoice XLSX as PDF" needs LibreOffice in the web image (about 300-400 MB).
    Left off for now: you may move the frontend to React or a newer stack later, and the PDF and
    Excel libraries will be chosen again then. The never-used period invoice program is still open.
- 2026-12-04: Billing -> Invoices -> Generate and Recalculate marked "not available" (owner's request).
  - The pages are still in the menu but show a plain notice and a greyed-out button. Before, they
    claimed a task was created that nothing would ever run. Now nothing is created or changed.
  - Same for the recalculate button on one invoice, restarting an old invoice task, and the
    scheduled "Generate invoice" action. Checked in the browser: no new tasks, no new console errors.
- 2026-12-04: The "maybe" jobs done (details in `docs/JOBS.md`, "How the jobs run now").
  - Archive old calls works again, same settings page as before: calls older than 365 days move
    to Archived Calls each night. Tested by archiving 75,824 calls (8.5-12 s) and moving them back
    unchanged. Switched **off on this Mac** so the test copy keeps its calls; turn on when live.
  - Fixed on the way: the archive tables lacked 8 columns, so the old archive lost some call data
    (DID billing seconds, forwarded DID). Added them; the engine now warns if they differ again.
  - Phone status (OK / UNREACHABLE / Unmonitored) and Asterisk version and uptime on the Servers
    page update every minute. Server load graphs fill every 10 s (checked on the Load stats page).
  - Leftover import tables are cleaned at 04:30. "Monthly balance log" is not needed: that page
    never existed in the old app.
  - Other never-used background tasks (CDR rerating, dispute import, CDR template export) show
    "Not available yet" and change nothing. Checked in the browser: no console errors.
  - Not checked yet: load graphs and phone status on the real Ubuntu server.
- 2026-12-04: Full billing check (Part 2, step 3). New command `mor-engine check-billing-all 32`
  re-prices every old call (1.5 million, up to 2024-10-20) with today's settings and compares with
  the price the old system stored. Took 41 minutes.
  - Provider cost: the same on all 1,502,336 outgoing calls (total 40,956.25 both).
  - Customer price: the same on 1,492,655 calls (99.36%). Total old 41,341.13, new 41,326.01.
    The 9,681 different calls all come from settings that were changed after those calls:
    - 9,476 calls of one device (user 144, device 237), 2024-09-25 to 2024-09-30 18:06: the old system
      charged 0.069, today's setup charges 0.065. The old records themselves switch to 0.065 at
      18:07 on 2024-09-30, so a number rule was added then.
    - 205 calls of two devices (19 and 41) on 2024-07-15 and 2024-08-01 used dial codes 996781 and
      996911. Today no number rule for those devices knows those codes (the 99678 rule now belongs to
      another device), so there is no price for them today.
  - DID calls: 7,616 of 8,496 the same (89.6%). The 880 different calls all happened before
    2024-09-27 22:00. On 2024-09-27 between 20:18 and 22:36 the DID prices were edited (229 changes);
    63 of the 64 DIDs involved had a price change after their last different call, and the 64th is
    no longer in use. 113 calls went to DIDs that today belong to another customer or a dial plan.
    The earlier check on all DID calls since 2024-10-05 was already 100% the same.
  - So: no pricing difference caused by the new engine. The old system priced each call with the
    settings of that moment; a check against older calls needs those old settings, which the
    database does not keep.
  - Results stay in the local test table `billing_check_results` for review (can be dropped).

- 2026-12-05: Every admin form saved once with the values already on the page (Part 2 step 2).
  New script `scripts/check-forms.py` opens all admin pages (3 clicks deep), fills each form the way
  a browser would and sends it. The local database is saved first and put back afterwards.
  - 201 forms: 122 saved fine, 44 gave the normal "please fill in" note (empty "new" forms),
    32 skipped on purpose (delete, send, import, pay, file upload), 3 flagged and all checked:
    not real faults (a log line, a field the page fills by JavaScript, SMS which is skipped).
  - Fixed forms that failed on the new Rails/Ruby: ring group save, voicemail settings, aggregates,
    provider and terminator contact details (were never saved), provider save, user groups,
    PBX pools, tariff create/edit, user statistics, active calls graph.
  - Saving a phone (device) no longer says "Cannot connect to Asterisk Server": the new system
    picks up phone changes by itself within 10 seconds.
  - Fixed: dates older than last year were not in the year list, so saving a subscription or a user
    without changes silently moved the date (subscription start 2024 -> 2025, block date 2023 ->
    2025). The list now always includes the saved year. Same fix on alerts.
  - Fixed: Servers -> Edit showed an empty IP box (no server device in the old data), so it could
    not be saved without typing the IP again. The box now shows the server's IP.
  - Same as the old system, left as is: "Default trunk for DID" shows the first trunk because the
    saved device (23) is no longer a trunk; "VM server active" off is stored as empty, read as off.
  - The checker itself first followed 4 links that change data (delete accountant group, apply
    taxes to all users, call booth member type, mark invoice sent). Found by comparing the whole
    database with the saved copy, the copy was put back, and the checker now skips such links.
  - Checked in the browser (logged in as admin): subscription edit (year 2024 kept), Default user
    (saved, all 74 settings unchanged), Servers -> Edit (saved, "Server updated"), device edit,
    accountant permissions, provider contact details, ring group edit, user edit. No JavaScript
    errors on any of them after two fixes below.
  - Fixed (also broken in the old system): the Default user page script stopped at once because
    the user type there is a hidden field without an id. Postpaid/prepaid switching and the minimal
    charge controls did nothing on that page; they work now.
  - Fixed (also in the old system): Accountant permissions page used two lists that were never
    defined, giving a JavaScript error. Defined as empty, so the page works the same, with no error.
  - Same check logged in as a customer (user 91, the one with the most phones; test password set
    in the local copy only, `CHECK_USER=<username> scripts/check-forms.py`): 31 pages, 14 forms,
    no errors. 2 notes are normal (empty "add CLI" form; "assign DID to trunk" form has no button
    when there are no free trunks, only the checker could send it).
  - Fixed (also in the old system): a customer saving their phone emptied the voicemail email the
    admin had set, when the customer is not allowed to edit it (the box is not on the page but the
    save still wrote an empty value). Now it is only written when the box is shown and allowed.
  - Resellers: none in the data and the add-on is skipped (`docs/SKIPPED.md`), so no reseller run.
  - Customer pages opened in the browser (admin "Login as" user 91): personal details, phones,
    rates, payments, invoices, financial statements, subscriptions, last calls, local calls,
    statistics, DIDs, CLIs, active calls, phone edit. No JavaScript errors after the fixes below.
    Phone 118 saved in the browser: voicemail email kept.
  - Fixed: Active calls sent customers (and anyone else) straight back to the start page. One
    line used the Rails 4 way to include a script file, which Rails 7 refuses. Now loads, and the
    list refreshes itself as before (admin page checked too).
  - Fixed (also in the old system): Active calls as a customer set up the user search boxes that
    customers do not have, giving a JavaScript error. Skipped for customers now.
  - Fixed (also in the old system): customer phone edit gave a JavaScript error when the customer
    may not change the caller ID (those boxes are not on the page).
  - Local database put back to the copy taken before the customer run (this also removes the
    test password of user 91).
- 2026-12-05: Last slow page fixed. Locations → devices in a location (320 phones) read each phone's
  user and provider one by one (660 database questions, 2–3 s). Now read once for the whole list
  (22 questions): 0.25–0.35 s in production mode, page exactly the same. DIDs list and Settings,
  the other two pages over 1 s, were only slow in development mode: 0.22–0.50 s in production mode.
  Step 2 now only waits on the owner's two invoice decisions.
- 2026-12-05: Step 5 (UX pass). Every admin page (304) and customer page (38) opened in Chrome with a
  script that records JavaScript errors, files that fail to load, and basic accessibility.
  Owner: the frontend will be rebuilt later, so only make every screen work now; skip layout.
  - Fixed: Provider rules, the Edit and Delete buttons and the on/off switch pointed to the old
    server's `/billing/...` address and did not work. Now use this server's address.
  - Fixed (also in the old system): page script errors on Recordings (no recordings on the page),
    Country statistics (no calls in the chosen period; the charts and Export button), New provider,
    Edit tariff (non "user by provider" tariffs), New device (no server list), Call flow edit
    (actions other than Forward), User statistics and DID edit. One shared fix covers the last
    ones: a field watcher whose field is not on the page is now skipped (`mor_observer_guard.js`).
  - Checked again after the fixes: no JavaScript errors on any page. What the check still lists is
    not something people open: background requests opened on their own (drag-to-sort lists etc.,
    they need data the page sends), a missing flag picture for "Eurosat Satellite" (missing in the
    old system too) and a Google Maps notice.
  - Found, left for the new frontend (owner's decision): pages are not built for phones (no
    phone-size setting, the left menu takes half the screen, tables cut off); most form fields have
    no label linked to them (4,779 of 5,143 on admin pages), most icons have no text for screen
    readers, some grey text is too light to read easily (#bbb, #808080, #9e9e9e on white).
  - Local database put back to the copy taken before the check.
- 2026-12-05: Owner chose how to update the frontend: modernise in place (same app, same menus and
  fields, current tools, screen by screen), not a separate React frontend. Plan A–E in `docs/PLAN.md`.
- 2026-12-05: Owner: keep the frontend the same as the old one for now, so the boss (who knows the old
  MOR) can review the project. The modernising plan waits until after that review.
- 2026-12-05: Owner decided the two open invoice items, so step 2 is done:
  - Period invoices (Billing -> Invoices -> Generate / Recalculate, program `mor_invoices`): never
    used on the old server; rebuild later, after everything else. The pages keep their plain
    "not available yet" notice. Invoices made with manual payments work as before.
  - "Invoice XLSX as PDF": stays off until the frontend update (it needs LibreOffice, 300-400 MB).
    The normal invoice PDF works.
- 2026-12-05: Call engine items marked "before going live" (`docs/ENGINE.md`):
  - A DID owner's running calls now count in the every-second balance check: when the owner
    pays for incoming DID calls, a new call is refused if running calls have used the money, and a
    running call is hung up when the money runs out. Tested with live test calls.
  - Public server address (NAT): now settings (`SIP_PUBLIC_ADDRESS`, `SIP_LOCAL_NETS`,
    `RTP_PORTS` in `compose.yaml`), no config file editing at go-live. Local values unchanged.
  - Ring groups: checked the old rules in the old code and real data. "Linear" rings one phone
    after another, each for the group's full time (as we did); every other strategy rings all
    at once (we did that only for "ring all"; fixed, but all 12 non-linear groups are "ring all"
    today, so nothing changes for them). Tested live both ways.
  - Speed: routing the same as before (about 2 ms; DID calls +0.25 ms for one extra indexed
    query). Billing unchanged. Not done: frozen balance while ringing (optional, the balance
    check covers it); voicemail after an unanswered ring group (with the PBX features).
- 2026-12-05: Phone system features (PBX), checked against the old code and data first:
  - Calls between phones (extensions): work, are not billed, and show on "Local calls"
    (`calls_local`), as before. The web app writes each phone's dial plan steps as the old one did;
    the engine loads them into Asterisk every 10 s.
  - Voicemail: a phone that is busy, offline or does not answer goes to its voicemail box; `*97`
    listens to your own box, `*89` to any box. Prompts and PINs as before. Not tested: voicemail
    by email (no mail program yet, a go-live item).
  - Feature codes `*72/*73` (forward all calls on/off), `*52/*53` (forward when no answer / failed),
    `*90/*91` (forward when busy): write and remove the same "call flow" rows as the old helper,
    with the same spoken prompts.
  - Calls to our numbers now use the phone's own call flows: forward, voicemail when nobody answers,
    ring groups with their own steps. A forwarded call is billed as in the old records: as an
    outgoing call of the forwarding phone, plus the DID call.
  - Not built, because the old server does not use them: IVR menus (1 exists, attached to
    nothing), queues (none), "quick forward DIDs" (1, on a DID that is not active).
  - Tests: `scripts/test-pbx-call.sh` (phones, voicemail, codes) and `scripts/test-did-call.sh`
    `forward | voicemail | rgsteps`; all pass. Speed: routing 1.84 ms (was 2.13), every new query
    uses an index (`docs/PERFORMANCE.md`).
- 2026-12-07: Go-live list (`docs/GO-LIVE.md`) and moving-day plan (`docs/MOVING-DAY.md`):
  - Customer phones connect to the old server by **IP address**, not by name (old server logs,
    Nov–Dec 2026: all 19 phones seen use the IP). Easiest move: the hosting company moves the old IPs
    to the new server, so no customer has to change their phone.
  - Invoices: every old invoice was made from a payment, with the payment's amount; the new system
    makes them the same way. No call-based invoices were ever made.
  - Quietest time for the move: Sunday morning 07:00–10:00 (2–4 calls an hour).
  - Found: the database copy we use ends on 2024-10-20, while the old server is still in use. A fresh
    copy is taken on moving day (practised first on the new server).
  - Still with the owner: email account, web address, backup place, IP move, who looks after the server.
- 2026-12-07: Sending email set up with the owner's Gmail (for now).
  - `.env` holds the account (`MOR_SMTP_*`); `scripts/set-email.sh` puts it into Settings → Emails
    in place of the old server's mailbox (which belongs to a separate project). Run after every import.
  - Safe test mode on this Mac (`MOR_MAIL_MODE=test`): emails go out only when every recipient is the
    Gmail itself; anything to a customer is saved as a file. Checked both ways.
  - Gmail App password in `.env`; a real test email went out through smtp.gmail.com and arrived in the inbox (not spam), checked by the owner.
- 2026-12-07: Voicemail to email works.
  - A new voicemail is emailed with the recording attached, with the old server's email text
    (signed with the sender name; for now "Voicemail Service", set at go-live).
  - Same safety as the web app's emails: on this Mac only the owner's Gmail gets real email; the
    230 customer boxes with an email address get files in `web/tmp/mail` instead.
  - Checked with real test voicemails: Gmail accepted the email to the test box; the other box's
    email was saved as a file.

- 2026-12-07: **Decision: the live system starts empty** (owner). It is the owner's own product, set up
  from scratch: no customers, rates, payments, calls or settings come from the old server. The old
  database copy stays on this Mac only for development and tests. `docs/GO-LIVE.md` updated (phones use
  a new server name, fresh provider and numbers, first test on the live server); the moving-day plan is
  no longer used. Next: an empty-database install, tested here, then the live-server setup.
- 2026-12-07: **Empty database for the live server built and tested** (`docs/INSTALL.md` part 1).
  - Product name **Ring.Guru**, company **Fixelcloud** (owner). Install puts them in the browser
    title, the company name under emails, and the copyright line.
  - `db/fresh/make-fresh.sh` makes `db/fresh/fresh-install.sql.gz`: all 178 tables and 429 indexes,
    built-in lists only (destinations, countries, currencies, codecs, roles, translations, …),
    one admin, one empty tariff, one LCR. Old company names, email addresses, server IP and
    passwords are removed; the script stops if any are found.
  - `db/fresh/install.sh` loads it into a new database and sets the admin password and names from
    the command line (never a default password).
  - Tested on a second database with its own web app and the call engine: log-in, 16 main pages,
    a new customer and phone through the normal forms, a test call answered and billed correctly.
    The test database was removed afterwards.
  - Next for the live server: production mode with HTTPS, daily backups, firewall, install steps.
    Later: the web pages and logo still say MOR (rebrand to Ring.Guru).
- 2026-12-07: **Check of every web page in Chrome** (owner asked, local test copy):
  - All 139 menu links of the admin menu opened: every one answered OK, none showed an error page.
  - All 134 pages loaded with their scripts: no JavaScript errors. One missing picture fixed (the
    flag of "Eurosat Satellite" in the country list was missing on the old server too; now uses the EU flag).
  - Main screens opened by hand (users, phones, tariffs, last calls with search, LCRs, providers,
    DIDs, payments, directions, settings): no browser errors.
  - For the owner to decide (not broken by us, see the chat of 2026-12-07): IVR voices page refuses to
    open (IVR was skipped); "Tariff conversion" waits about 7 s for Kolmisoft's server, then says it
    could not load templates; "Rerating" says not built yet.
  - Slow but known: Statistics → First activity and Resellers (all-time reports, 1.6–2.1 s, recorded in
    `docs/PERFORMANCE.md`); DIDs list 1.1–1.4 s only in development mode (0.4–0.5 s in production mode).
- 2026-12-07: **Nothing tied to Kolmisoft or the old project any more** (owner asked).
  - Removed from the web app: every call to Kolmisoft's servers (tariff conversion service and its
    page, daily currency rates, cloud archive credentials), crash reports to Kolmisoft and Bugsnag,
    about 160 "?" help links and the "Manual" link to Kolmisoft's wiki, the licence nag message, and
    Kolmisoft-only translation texts. Error messages now say the reason in plain words. The list is
    in `docs/SKIPPED.md`.
  - Call engine: the 4 Kolmisoft voice prompts for feature codes (call forwarding on/off, "enter
    number", "goodbye") are now Asterisk's own free prompts. Tested with real test calls: all 6
    forwarding codes (*72 *52 *90 on, *73 *53 *91 off) set and clear forwarding and play the new
    prompts. Engine tests pass.
  - Logo: a simple **Ring.Guru** logo; the old company's logo and the Kolmisoft/MOR logos were deleted
    (`db/migrations/007_ringguru_logo.sql` replaces the old `004_logo_file.sql`). A real logo can be
    uploaded in Settings → Setup.
  - Footer: the old "Mlk X14" label (setting "Version") is now "Ring.Guru", so it reads "Ring.Guru by
    Fixelcloud"; a fresh install sets it to the product name too.
  - Local test copy of the database: company name Fixelcloud, browser title Ring.Guru, the old
    company's addresses, support emails and email-template signatures removed
    (`db/migrations/008_own_company_details.sql`); hang-up reason texts no longer point to Kolmisoft
    (`009_hangup_texts.sql`). Old customers stay as test data (one still has an old address as its
    low-balance alert).
  - Empty live database rebuilt: its check now also stops on the word "Kolmisoft"; no web addresses
    left in it. 178 tables, 429 indexes.
  - Checked: all 61 changed Ruby files and 16 page templates compile; after a fresh log-in 15 main pages
    open with the new name and logo and no old names or errors; a search of the whole project (outside
    `reference/` and the docs that describe the old system) finds no "Kolmisoft", "Teleform" or old
    server name. Not changed: the web code is still based on Kolmisoft's MOR code (rights confirmed by
    the owner), and some page texts still say "MOR" (rename only when the owner decides).
- 2026-12-07: **Add-ons stay visible for now** (owner). The skipped add-ons (Auto Dialer, Callback,
  Calling Cards, Call Shop, SMS, Resellers) keep their menu entries and their ON/OFF status in the start
  page's ADDONS box. With the frontend update, a guide window explaining each add-on will be added
  (`docs/PLAN.md`, step D). Nothing in the app was changed for this.
- 2026-12-07: **Production setup built and tested here** (`docs/INSTALL.md`, section 2).
  `compose.prod.yaml` starts the live stack: web app in production mode behind HTTPS (Caddy, automatic
  certificate), MySQL only reachable on the server itself, engine jobs blocked from the internet, secure
  login cookie, safer database writes, automatic restarts, limited log size. Tested on this Mac with the
  empty database: all parts healthy, 16 main pages without errors, SIP answers, backups work.
  Not yet tested: real certificate (needs the domain) and a real call on the live stack.
- 2026-12-07: **Fixed: some pages lost messages and settings.** Since the Rails upgrade, 5 pages that save
  form values in the login session (Providers, Provider billing, Servers, LCR edit, Dynamic blacklisting
  settings) made the whole session fail to save for that page. Fixed on those pages, plus a general
  safeguard for all old code (`web/config/initializers/legacy_params_session.rb`).
- `scripts/check-browser.mjs` takes extra Chrome options (`CHROME_EXTRA`), e.g. to test the local HTTPS copy.
- 2026-12-07: **Daily backups built and tested here** (`docs/INSTALL.md`, section 3). Every night the
  live server saves the database, voicemail, logo, invoice templates, HTTPS certificates and settings;
  kept 14 days, optionally copied (encrypted) to an outside place. `scripts/restore-server.sh` puts a
  backup back after saving the current state first. Tested: backup, restore, timer, clean-up, damaged
  and failed backups. Takes 24 s for the full old data without slowing calls. Still needed from the
  owner: where the outside copy should go (`docs/GO-LIVE.md` item 3).
- 2026-12-07: **Firewall built and tested here** (`docs/INSTALL.md`, section 4). `scripts/server-firewall.sh`
  closes every port of the live server except SSH, web, SIP and call audio, and slows SSH password
  guessing to 6 tries a minute (optional: SSH only from your own addresses). New in the engine: a SIP
  password guard. An address that fails 20 SIP logins in 10 minutes is blocked automatically and shows on
  Settings → Blocked IPs, where Unblock works as before. Tested with the real Asterisk and in a test
  Ubuntu machine; calls are not slower. Still to test on the live server: the firewall's start-up service
  and the SSH safety question.
- 2026-12-08: **Install scripts built and tested here** (`docs/INSTALL.md`, section 5). Two commands
  set up the live server: `scripts/copy-to-server.sh root@<server>` on the Mac, then
  `sudo scripts/server-install.sh` on the server. The install script:
  - installs Docker and makes all passwords;
  - builds and starts everything with the empty database, and shows the admin password once;
  - offers the firewall.
  The same two commands also do updates; running them again keeps settings and data.
  Tested in a fresh Ubuntu 24.04 machine (Docker install, settings) and on this Mac (full install, HTTPS
  login, a second run changing nothing). Fixed on the way: two files the web app needs were left out of
  git by mistake. Next: run it on the real server (needs the server and the web address).
- 2026-12-08: Test calls on the live setup. New `scripts/test-live-call.sh`: on the live server (before a
  provider is connected) it adds a test customer, phone and pretend provider, makes 3 calls through
  Asterisk and the engine, checks result, price, provider cost, balance and call history, then removes
  everything it added. On a fresh live install on this Mac: 8 runs in a row, all 13 checks OK, nothing
  left behind; the test call also showed in the web app's Last calls page (0.65 s). Found on the way: the
  test tool (SIPp) repeated its SIP message ids in fresh containers, so Asterisk mixed up two calls; the
  script now avoids that (real phones do not do this). Not tested: real audio, a real provider, a real server.
- 2026-12-08: **Five open points closed** (owner: "fix these 5"):
  - **Alerts** (`docs/INSTALL.md`, section 6). `scripts/server-alerts.sh` checks the live server every
    5 minutes: disk, all parts running, login page answering, nightly backup. It emails `ALERT_EMAIL`
    after 2 bad checks in a row, again every 12 hours while it lasts, and once more when it is fixed.
    The install switches it on. Tested on the live setup here with the email saved to a file.
  - **Rebrand to Ring.Guru** everywhere it is visible: page titles, menu texts in all 46 languages,
    hang-up reason texts and the payment notification emails (`db/migrations/010_ringguru_texts.sql`,
    also in the rebuilt empty database). Menus and screens stay where they were. Checked by opening all
    237 pages of the fresh live setup: no "MOR" or "Kolmisoft" left on screen.
  - **Two slow reports** (Statistics → First activity and Resellers): about 2 s → 0.3–0.4 s.
  - **Never-used extras** (period invoices, CDR rerating, frozen balance while ringing): set aside
    with the reason in `docs/SKIPPED.md`.
  - **Click-through**: every admin page (303 on the old data, 237 on the empty live setup) was
    opened automatically. Fixed on the way: Settings → Permissions for accountants/resellers crashed;
    SMS LCR → Change order was broken (drag and drop works again); the location rules page went from
    1.4 s to 0.5 s; 7 small crashes when a page was opened without the expected details now give a
    normal answer; 4 page parts that only work inside their page (drag-and-drop saves, Call Tracing,
    Calls per hour rows) now lead back to that page when opened on their own. All 303 pages were then
    opened in Chrome: no JavaScript errors left, except a Google Maps notice on the set-aside maps page.
    All pages load in under 1 s except two noted in `docs/PERFORMANCE.md`.
    Not done: the owner's own click-through and the boss review (`docs/GO-LIVE.md` item 9).
- 2026-12-09: **Installed on the live server** (`5.75.244.191`, Ubuntu 24.04). With two commands from
  this Mac, in about 25 minutes. All parts are healthy, the web page opens over HTTPS (with a browser
  warning until there is a web address), the firewall is on, alerts are on, a backup works, and the
  test calls pass (6 runs in a row). Fixed on the way: HTTPS on a bare IP address, and a timing problem
  in the test-call script. Details and how to log in: `docs/INSTALL.md`, section 5, "Live server". Still
  needed: web address, email account, provider, alert address, outside backup place.
- 2026-12-09: Live server: Setup → Voices sent you back to the dashboard with "Cannot access:
  /home/mor/public/ivr_voices/" (the folder was missing in the web part). The folder now comes with the
  web part (`docker/web/Dockerfile.prod`, and `Dockerfile` for this Mac). Checked on the live server:
  Voices and New voice open.
- 2026-12-10: Failed forms showed "User was not created" with empty "*" lines instead of the reason
  (Rails 7 lists form errors differently). One compatibility file
  (`web/config/initializers/legacy_errors_each.rb`) brings the reasons back in all about 40 places.
  Checked on the live server: a 7-letter username now says "Username must be longer than 7 characters"
  (minimum 8, same setting as the old server), and an 11-letter one creates the user.
- 2026-12-10: First real phone test on the live server: two phones (Linphone on the Mac and on a
  mobile) called each other through Ring.Guru, answered, with sound; the call is in Local calls. Found
  on the way: the test-call script's test rows (ids 900001 and up) made new customers and phones get
  numbers right after them (900003 ...), and the script's cleanup deletes that range. It now stops
  before changing anything when real data is in that range, and puts the numbering back after its
  cleanup. Checked: with the owner's test customer present it stops and nothing is deleted.
- 2026-12-10: Before connecting the first real provider: the test-call script now deletes only its own
  exact rows (ids 900001/900002), so it runs next to real data. Run on the live server with the
  owner's test customer present: all checks OK (answered call priced right, no-price and zero-balance
  calls refused), the owner's customer, phones and calls untouched. Checked the firewall (SIP 5060,
  audio 10000-12999 open) and the public address for audio. Meeting checklist: docs/PROVIDER-CHECKLIST.md.
- 2026-12-10: Load test on the live server (`scripts/load-test-live.sh`). Limit of this 2-core server:
  about 20 new calls per second and about 200 calls at once, with billing exactly right; at the old
  peak (26 per second) 118 of 1,560 calls failed because the processor was full. Recommendation: at
  least 4 cores / 8 GB before traffic nears 150 calls at once. Fixed: open-files limit that stopped
  Asterisk at about 100 calls at once. Found: one IP can start at most about 10 calls per second with
  password (20 with IP login), the old firewall rule; a Docker restart takes about 20 minutes because
  of the 3,000 audio ports (to be improved). Details in `docs/PERFORMANCE.md`.
- 2026-12-10: Asterisk on the live server now runs on the server's own network instead of behind
  Docker's port forwarding. Restart: 1 second instead of about 10 minutes. Calls also got faster:
  repeated load test, 20 calls per second with no failures, and the old peak (26 per second, 295 at
  once) with no failures and billing exact, on the same 2-core server, though with no spare
  processor. Test calls pass; control ports checked closed from the internet. Details in
  `docs/PERFORMANCE.md`.
