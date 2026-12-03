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
| 4 | Asterisk 22 + PJSIP, softphone call works | ⏳ Pending | Needs `asterisk -V` and `/usr` from the old server |
| 5 | Simple call engine (balance, rate, limit, charge) | ⏳ Pending | |

## Waiting on the owner

- Which add-ons are still wanted? Calling cards, call shop, callback, resellers, SMS and recordings are
  switched on but have no data (see `docs/FEATURES.md`).
- Optional: turn off automatic updates in Docker Desktop (Settings → Software updates). An update
  restarted Docker in the middle of the first import.
- Company logo: the setting `Logo_Picture` points to `logo/6060.jpeg`, but the file is `6060.jpg`
  (same on the old server, so the logo is missing there too). Fix the setting, or leave it?
- Before day 3: `asterisk -V` and a copy of `/usr/lib/asterisk`, `/usr/lib64/asterisk`, `/usr/src`,
  `/usr/local` from the old server.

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
