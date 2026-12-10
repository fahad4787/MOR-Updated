# Performance targets and measurements

The new system must be at least as fast as the old one. This file holds the targets (from the old
data) and every measurement we take while building.

## Old system's peak load

Worked out by `scripts/peak-load.sh` from the 2,137,787 calls between 2024-07-01 and 2024-10-20
(server time). "Concurrent" counts ringing and talking time together (`duration`).

| Measure | Old peak | When |
|---|---|---|
| Calls at the same time | **274** | 2024-09-10 18:50 |
| New calls in one second | **26** | 2024-10-15 14:52 |
| Busy second (99th percentile) | 10 new calls | |
| Busiest hour | 24,488 calls (6.8 per second on average) | 2024-09-10 18:00 |
| Busiest day | 131,976 calls | 2024-09-10 |
| Average day | 19,434 calls | |
| Old setting "maximum active calls" | 500 | `conflines` |

### Targets for the new system

| Target | Value | Why |
|---|---|---|
| Concurrent calls | at least **550** (2 × old peak) | headroom over 274, and above the old 500 limit |
| New calls per second | at least **50** (2 × old peak) | headroom over 26 |
| Added call setup time (authorise: balance + rate + route) | under **100 ms** at 50 calls per second | CLAUDE.md rule |
| Common web pages with real data | under **1 s** | CLAUDE.md rule |

These are checked with SIPp load tests in Part 2 of the plan.

### Old server's own load samples (`server_loadstats`, 2024-09-20 to 2024-10-20)

| | Average | Highest |
|---|---|---|
| Whole CPU (%) | 0.68 | 10.7 |
| Asterisk CPU (%) | 4.49 | 161.6 |
| MySQL CPU (%) | 1.30 | 39.1 |
| Disk busy (%) | 3.16 | 70.99 |

The old server was mostly idle. Its peaks came from Asterisk (calls), not from the database.

## Database notes

- MySQL 8 has no query cache (the old 5.6 server used one). Caching moves to memcached (`dalli`),
  as the old app already did for some pages.
- `conflines` has 5 copies of the same index on `name` (`name` … `name_5`). Kept for now (rule:
  never drop an old index without checking). Removing the 4 copies can be considered later.
- Slow query log is on locally, at 1 s (`docker/mysql/conf.d/mor.cnf`).

## Measurements log

| Date | What | Result |
|---|---|---|
| 2026-12-03 | Import of `mordb.sql` (1.2 GB) into MySQL 8.4 in Docker | 2 min 47 s, 177 tables, 418 indexes, 3 triggers (all match the dump) |
| 2026-12-03 | Peak-load analysis of 2.1 M calls | 29 s |
| 2026-12-03 | Web pages, Rails 7.2, **production mode**, real data, logged in as admin (`scripts/smoke-pages.sh`, warm, 3 runs) | Login page 0.40 s; main 0.11 s; users list 0.65 s; devices (all) 0.61–0.78 s; tariffs 0.08 s; last calls 0.06 s. All under the 1 s target |
| 2026-12-03 | Users list before/after removing per-row queries (Devices(N) count and PBX-user count now 1 query each) | 526 → 328 SQL queries; production 0.81–0.96 s → 0.65 s. Device counts checked identical against direct SQL for all 100 users on the page |
| 2026-12-03 | Same pages in development mode (for reference only: per-query logging and code reloading make it 2–4× slower) | users 2.0 s, devices 1.5 s, others 0.3–0.5 s |
| 2026-12-03 | Call statistics from MySQL instead of Elasticsearch (`web/lib/elasticsearch/es_mysql.rb`): 37 report queries, **one day** (2024-10-15, about 23,000 calls), no cache | All 35 date-limited reports 4–240 ms, the busiest (aggregates by destination group, user and provider) 534 ms |
| 2026-12-03 | Same 37 reports, **20 days** (2024-10-01 to 20, 413,298 calls), no cache | Most 1.1–3.5 s; aggregates 8 s. Each pass over 400,000 calls costs about 1 s on this Mac |
| 2026-12-03 | Index hint for date-range statistics (`FORCE INDEX` on the selective indexes: date, caller, unique id, DID) | Admin quick stats, 20 days: 4.7 s → 1.3 s; loss-making calls 3.5 s → 1.2 s; same totals. Without it MySQL merged two near-useless indexes (hang-up cause + reseller) |
| 2026-12-03 | All-time reports (no date): Statistics → Resellers (2.1 M calls grouped by reseller and user), System stats | 1.7–2.3 s and 0.7 s. A 2-column index was tried: 1.7 s → 0.8 s; not kept, because it slows every call insert for a rarely used page |
| 2026-12-07 | All-time report Statistics → First activity (counts every customer who ever called, 1.5 M calls, same code as the old system) | 1.6–2.1 s, development mode. Same choice as Resellers: no extra index, because it would slow every call insert for a rarely used page |
| 2026-12-03 | Pages in Chrome (development mode), 2024-10-15 | Profit and Calls per day under 1 s; System stats 2.0 s (all time); Last calls 2.1 s, of which statistics 0.14 s and drawing the call rows 1.8 s (about 1,000 repeated settings lookups) |
| 2026-12-03 | Last calls, one day (2024-10-15, 100 rows per page): rows now load their devices, DIDs, providers, users and destinations in one query each, and read page-wide settings (time format, full caller ID, hidden digits) once | 1,100 → 68 SQL queries per page; development 2.1 s → 0.63–0.85 s; production 0.25–0.47 s (users list unchanged at 0.77 s). Page HTML compared before/after for 3 pages (15 Oct pages 1 and 7, 20 Oct): identical except the random security tokens. Chrome: 100 rows, no console errors |
| 2026-12-03 | Call routing decision (engine `decide`: caller, location rules, LCR providers, rates), test call through Asterisk | Answered call 27 ms (first call, cold); refused call 7 ms |
| 2026-12-03 | Replay of the last 50,000 real answered calls through the new routing (`mor-engine check-routes 50000`) | Same localised number, same first-choice provider and old provider in list: 50,000 / 50,000; 0 refused. Median 2.45 ms, p95 3.1 ms, max 147 ms (one outlier) |
| 2026-12-03 | Same replay after the 4 new engine indexes (`db/migrations/001_engine_indexes.sql`: rates(tariff_id,prefix), locationrules, providerrules, days(date)) | 3,000 / 3,000 match, median 2.5 ms. EXPLAIN: every per-call query uses an index; `locationrules` still reads its 122 rows (nearly all are location 1), which is correct and under 1 ms |
| 2026-12-03 | Real softphone call from the Mac (whole route step: decision + `activecalls` insert + AGI replies) | 65 ms on the first call after about 17 min idle; `bench-route` right after: median 2.5 ms, p95 6.2 ms, max 23 ms. Under 100 ms, but the cold first call is to be investigated on Day 4 |

Notes on the web timings:
- The old server's page times were never recorded, so there is no old number to compare yet. Remaining
  cost on users/devices is page rendering (about 0.5 s of Ruby for 100 rows); database time is 20–70 ms.
- Devices (all) still runs about 330 queries (provider and blocked-IP lookups per row); most hit the
  per-request cache. Next candidate if it gets slower with more rows.

Notes on the statistics timings:
- Totals were checked equal to plain SQL: profit (calls, answered, revenue, provider cost, distinct
  users), hang-up causes, Last calls totals and Calls per day, for one day and for 20 days.
- The old server read these from Elasticsearch, which keeps its own pre-built copy of the calls. Its
  times were not recorded. Ranges up to a few days are well under 1 s; month-long ranges take
  1–8 s. If month-long statistics are used often, the fix is a small daily summary table kept up to
  date as calls are written (same totals, read in milliseconds).

Notes on the call timings:
- Target: call authorisation adds well under 100 ms. The routing decision takes about 2.5 ms; the
  147 ms maximum was one query in 50,000 (likely MySQL flushing to disk on this Mac). Watch it in the
  Day 4 load test.
- Many calls at once: measured in the load test below.
### Day 4 measurements

| Date | What | Result |
|---|---|---|
| 2026-12-04 | Day 4 prices: re-price the last 100,000 real answered calls (`mor-engine check-billing 100000`), user rate found through the full routing decision | User and provider side: rate, billed seconds, price and prefix the same in 100,000 / 100,000 (first run without the location-rule tariff: rate the same in only 7,782 / 20,000) |
| 2026-12-04 | Routing replay after Day 4 changes (balance, limits, loss check, rule tariff), `check-routes 50000` | 50,000 / 50,000 same number and first provider, 0 refused. Median 3.2 ms, p95 4.4 ms, max 111 ms (one outlier while the price check ran at the same time) |
| 2026-12-04 | Whole route step in live test calls (decision incl. balance and call-limit queries + `activecalls` insert + AGI replies) | First call right after an engine restart 14 ms (decision 8.6 ms); warm 10–18 ms; refused for low balance 2.2 ms. The 65 ms seen on Day 3 did not come back; the engine's once-a-second balance check now keeps database connections warm |
| 2026-12-04 | `bench-route` for a real customer code (device 75, location rule switches to tariff 5) | 500 runs: median 3 ms, p95 4 ms, max 7 ms |
| 2026-12-04 | EXPLAIN of the new per-call queries: user's active calls and cost so far, device's active calls, rule tariff, user rate | All use an index (`activecalls.user_id_index`, new `src_device_id_index` from `db/migrations/002_billing_indexes.sql`, tariffs primary key, rates `tariff` index) |

### Incoming DID calls, 2026-12-04

| What | Result |
|---|---|
| DID prices: `mor-engine check-did` on all 1,636 answered DID calls since 2024-10-05 | Owner, incoming and provider price and billed seconds the same in 1,636 / 1,636; DID owner the same in 1,635 (DID 99 lost its owner after that call) |
| Outgoing calls after the DID change (`check-routes 2000`, `check-billing 2000`) | 2,000 / 2,000 the same (no change) |
| `bench-route` outgoing, device 75 (500 runs), old engine build vs new, same minute | old median 3.55 ms, new 3.55 ms (no slower: active DID numbers kept in memory, no extra query). Day 4 measured 3.0 ms on a quieter machine |
| `bench-route` provider → DID to a phone (500 runs) | median 1.8 ms, p95 2.2 ms |
| `bench-route` provider → DID to a ring group (500 runs) | median 2.4 ms, p95 2.9 ms |
| Live DID test call (whole route step) | 9.6–11.7 ms (decision 4.0–4.5 ms); refusals 1.0–3.2 ms |
| EXPLAIN of the new per-call queries | `dids` by `did_index`, `didrates` by `did_index`, `devices` by `name_index`; new indexes `activecalls.did_id_index` (DID call limit) and `ringgroups_devices.ringgroup_id_index` (`db/migrations/003_did_indexes.sql`) |

### Before-go-live call engine items, 2026-12-05

DID owner's running calls in the balance check, ring group timing, public address settings.

| What | Result |
|---|---|
| `bench-route` (500 runs, twice, old build vs new build, same minute): outgoing device 75 | old median 1.93 / 1.98 ms, new 1.96 / 1.99 ms |
| `bench-route` provider → DID to a phone | old 1.85 / 1.86 ms, new 2.13 / 2.13 ms (one extra indexed query: the owner's running calls, only when the owner pays a DID rate) |
| `bench-route` provider → DID to a ring group | old 2.56 / 2.50 ms, new 2.80 / 2.54 ms |
| EXPLAIN of the changed queries (owner's running calls, per-second balance check) | `activecalls.user_id_index` and new `activecalls.dst_user_id_index` (`db/migrations/006_activecalls_did_owner_rate.sql`); no table scans |
| Per-second balance check | still one query for all users per second; adds the owner's DID calls by index |

## Load test (SIPp), 2026-12-04

`scripts/load-test.sh RATE TALK_MS SECONDS`: 50 test phones (SIPp) call through Asterisk 24 and the
engine to a pretend provider (SIPp) that answers every call. Each call is a full call: password
challenge, routing decision, balance and call-limit checks, ringing, answer, talk, hang-up, call
history row, and charging the user and the provider. Everything runs on this Mac (Docker: 12 CPUs,
8 GB), so the phones, the provider, Asterisk and MySQL share one laptop.

"Call setup" is what the phone sees: from sending the INVITE with its password to the 200 OK (it
includes Asterisk, the engine and the provider answering). "Routing step" is the engine's whole AGI step
(decision + `activecalls` row + replies to Asterisk). "Decision" is the engine's own work.

| Test | Calls | Most at once | Failed | Call setup median / p95 / p99 / max | Routing step median / p95 / p99 | Decision median / p95 / max | Peak CPU (% of one core): Asterisk, engine, MySQL |
|---|---|---|---|---|---|---|---|
| Old peak: 26 calls/s, 10.5 s talk, 60 s | 1,560 | **274** | 0 | 23 / 37 / 50 / 152 ms | 8.7 / 15 / 22 ms | 4.6 / 7.7 / 20 ms | 136, 53, 61 |
| **Target: 50 calls/s**, 11.5 s talk, 60 s | 3,000 | **578** | 0 | 32 / 45 / 54 / 76 ms | 13 / 20 / 24 ms | 6.9 / 10 / 22 ms | 262, 109, 126 |
| Target, but all 50 phones belong to **one customer** (one balance) | 3,000 | 587 | 0 | 29 / 52 / 144 / 279 ms | 12 / 24 / 58 ms | 6.6 / 13 / 90 ms | 410, 173, 191 |
| Stress: 100 calls/s (4× old peak), 40 s | 4,000 | **1,177** | 0 | 57 / 136 / 226 / 592 ms | 22 / 51 / 72 ms | 9.1 / 16 / 521 ms | 461, 151, 220 |

Checked in every run: all calls ANSWERED in call history with the right length; the users' balances
went down by exactly the sum of the call prices (difference below 0.0000001 over 3,000 calls); no
active calls or Asterisk channels left afterwards; no engine errors.

What it means:
- **Targets met**: 578 calls at once (target 550), 50 new calls per second (target 50), engine routing
  step 13 ms median and 24 ms p99 at 50 calls per second (target: well under 100 ms).
- The new system handled 4× the old peak with no failed calls; setup time grows at that load (p95
  136 ms) because the laptop runs out of CPU.
- Slowest calls: they bunch in the same split-seconds, and MySQL's own timings show every per-call
  query under 1 ms on average (slowest single one 16 ms). So the rare 100–500 ms calls are moments when
  the whole Mac is busy, not a slow query. A real server runs only Asterisk + engine + MySQL.
- Asterisk does most of the work (2.6 cores at 50 calls/s, about 0.5 GB memory). The old server's
  Asterisk peaked at 1.6 cores (`server_loadstats`) at 274 calls; 1.4 cores here for the same load.
- Web pages during the load (production mode, `scripts/smoke-pages.sh` on a second web server at port
  3001 while 50 calls/s ran; 3 runs each). Main page 0.13–0.23 s, tariffs 0.13–0.22 s, last calls
  0.11–0.14 s: fine. **Users list 1.31–1.45 s and devices list 1.22–2.40 s: over the 1 s target**
  (0.59–0.74 s and 0.52–0.70 s with no calls). Their time is mostly Ruby building 100+ table rows,
  which competes for CPU with Asterisk on this laptop. Calls were not affected (3,000 / 3,000, 585 at
  once, routing step 17 ms median). Fixed the same day, see "Users and devices lists made lighter" below.
- The pretend provider sends no audio, so this measures signalling, routing and billing, not audio
  (each call does reserve audio ports; the test uses ports 10000–20000).

## Users and devices lists made lighter, 2026-12-04

Both pages built the same things again on every one of their 100 rows. Now each is built once per page.
The HTML the browser gets is byte-for-byte the same as before (compared with the security tokens removed).

| Change | Where |
|---|---|
| Each icon `<img>` tag (15 per user row, about 10 per device row) is built once per page. Building one meant an asset lookup plus a deprecation message with a stack trace, because the icons sit in `public/images` | `web/config/initializers/image_tag_page_cache.rb` |
| Plain translations (`_('Edit')`) are kept in memory per language (not in development, where files change) | `web/config/initializers/i18n_wrap.rb` |
| "Show recordings?" is worked out once per request, not once per row | `ApplicationController#show_rec?` |
| Settings read on every row (`nice_number_digits`, `Show_ip_in_device_list`) are read once per page | `ApplicationHelper#page_confline_value` |
| Users: tariff link uses the tariff already loaded with the user list, no per-row tariff query | `users/list.erb` |
| Devices: users and providers are loaded in one query each (`preload`), and the blocked-IP warning uses one query for the page instead of one per device | `DevicesController#devices_all` |

Measured in production mode (port 3001, 5 runs each from inside the app; `scripts/smoke-pages.sh` for
the full request from outside):

| Page | Before: page build | After: page build | Before: SQL queries | After: SQL queries | While 50 calls/s run (smoke-pages, 6 runs) |
|---|---|---|---|---|---|
| Users list (100 users) | 370–550 ms | **180–225 ms** | 327 | 29 | before 1.31–1.45 s → **after 0.60–0.74 s** |
| Devices list (100 devices) | 380–520 ms | **140–265 ms** | 391 | 23 | before 1.22–2.40 s → **after 0.31–0.50 s** |

Both now meet the 1 s target while 50 new calls per second run on the same laptop. The calls in that run:
3,000 of 3,000 answered, 589 at once, call setup median 47 ms / p99 134 ms, routing step median 21 ms /
p99 60 ms, balances correct, nothing left hanging.

Checked: the blocked-IP warning gives the same answer as the old per-row check for all 100 devices (tested
with a temporary blocked IP that was rolled back, because the data has none). Both pages opened in Chrome
(development server, port 3000) with 100 rows each and no console errors.

## Call engine: fail-over, clean-up and LCR time periods, 2026-12-04

LCR time periods (switch to another LCR at certain hours / weekdays) first read `lcr_timeperiods`
on every call. A/B test, `mor-engine bench-route 75 <number> 500`, three alternating rounds each:

| Version | Median per round |
|---|---|
| Without time periods | 5.23 / 5.09 / 5.12 ms |
| One extra query per call | 6.17 / 5.90 / 5.55 ms (**0.5–0.8 ms slower**, not accepted) |
| Without time periods (2nd run) | 4.90 / 5.05 / 4.86 ms |
| Periods kept in memory, re-read every 3 s (final) | 4.85 / 5.07 / 4.96 ms (**no difference**) |

(A first try at the final run, while other work on the Mac pushed the load average to 25–43, gave about
50 ms for both versions; it was repeated once the load was back to about 10.)

The active-calls clean-up runs once a minute, outside the call path: one indexed query on
`activecalls` (by `server_id`) and one Asterisk channel list; nothing is added per call.

After the changes: `check-routes 2000` 2,000 of 2,000 same (first choice, localised number), decision
median 9.1 ms / p95 11.2 ms (replay includes reading each old call); `check-billing 2000` 2,000 of
2,000 same for user and provider rate, billed seconds, price and prefix.

## Web screens, 2026-12-04 (Part 2 step 2)

Measured in the development server (one request at a time, not production mode):

| Page | Before | After | Why |
|---|---|---|---|
| Old calls | 60 s | 0.29 s | Asked Kolmisoft's server for cloud-archive credentials; now only when set up |
| Tariffs → Conversion | over 90 s | about 7 s | One try with a 10 s limit instead of three without a limit |
| `/locations/location_devices/1` | 3.2 s (2.0 s on 2026-12-05) | **0.54 s** dev, **0.25–0.35 s** production | 320 phones; user and provider were read one by one (660 queries). Now loaded once for the list (22 queries). Page HTML byte-for-byte the same |
| `/dids/list` | 1.7 s | not changed; **0.37–0.50 s** in production mode (2026-12-05) | Only slow in development mode |
| `/functions/settings` | 1.9 s | not changed; **0.22–0.38 s** in production mode (2026-12-05) | Only slow in development mode |

## Scheduled jobs, 2026-12-04

Real data copy (2.16 M calls before clean-up).

| Job | Old | New |
|---|---|---|
| Delete not answered calls older than 45 days, first run (626,955 calls) | Old program re-read from the oldest call each batch (slower with a backlog) | 45.7 s |
| Same job, hourly run after that | — | 3.5 s first check, about 0.2 s once it only looks at the last day |
| `hourly_actions` | — | about 13 s (10 s is the old built-in random wait) |
| `daily_actions` | — | about 4 s |
| Monthly subscription charge, 147 users (1 Oct 2024 run) | about 8 s (from the old `actions` times) | 5 s |
| Database backup, 176 tables, 55 MB file | — | about 1 min 40 s |
| Database restore from that backup (includes saving the current database first) | — (old program also unpacked the file to disk first) | 3 min 46 s: save 77–84 s, load about 2 min 30 s |
| Restore refused (missing or damaged file) | Old program found out while loading | Under 1 s, nothing changed |
| Archive old calls (75,824 calls + details into `calls_old`, batches of 250, `calldate` index used per EXPLAIN) | — | 8.5–12 s (about 6–9k calls/s); live calls keep working, each batch is a short transaction |
| Phone status + server info (`pjsip show contacts`, update only changed devices) | Every minute | Under 1 s each minute |
| Server load sampling (`/proc` read every 2 s, one insert every 10 s) | Every 10 s | Small: one row insert per 10 s |

## Firewall, 2026-12-04

| What | Old | New |
|---|---|---|
| Block / unblock from the web page takes effect | Up to 1 minute (cron) | Up to 15 s |
| One firewall round (DB read, firewall update, page rows) | 3 shell scripts, many `mysql` and `iptables` calls | About 0.14 s, one program start included |
| Per-packet cost | iptables rule lists, string search in every SIP packet | nftables sets (hash look-up), fixed-offset INVITE check |
| Call path | Not touched | Not touched (the engine does not wait for the firewall) |

## Invoices, 2026-12-04

Development mode, copy of the real data (387 invoices). Times from the browser.

| What | Old | New |
|---|---|---|
| Invoice PDF (simplified) | — | 0.36-0.55 s |
| Invoice Excel (XLSX) | — | 0.14-0.17 s |
| Invoice CSV | — | 0.13-0.15 s |
| Detailed / by Caller ID PDF (most calls) | — | 1.7 s / 2.1 s |
| Statement of account PDF, 4 months | — | 0.27 s |
| Invoices list CSV, 387 invoices | — | before fix 925 ms (400 queries); after 240 ms (one query for users) |
| All invoices as XLSX ZIP, 387 invoices | — | first time 62 s (each file is made once, as before); after that 0.42 s |

### Full billing check, 2026-12-04

| What | Result |
|---|---|
| `mor-engine check-billing-all 32`: every old call (1,502,336 outgoing + 8,496 DID) re-priced through the full routing decision | 41 min 21 s, about 350–380 calls/s with 32 workers. Limited by MySQL CPU on this Mac (about 8 small indexed queries per call, each under 1 ms). With 8 workers: about 120 calls/s |
| Results | Provider price 100% the same; customer price 99.36% the same; DID prices 89.6% the same. All differences explained by settings changed after the calls (see `docs/PROGRESS.md`, 2026-12-04) |


### Phone system features, 2026-12-05

| What | Result |
|---|---|
| `bench-route`, DID call from device 900002, 500 runs (twice) | median 1.84 / 1.87 ms, p95 about 2.1–2.2 ms (before: 2.13 ms median) |
| `bench-route`, outgoing call device 75, 500 runs (twice) | median 1.93 / 1.92 ms (before: about 1.96 ms) |
| New per-call queries (EXPLAIN) | phone by extension: `extension_index`; phone by id and dial plan: `PRIMARY`; settings: `name` index |
| Feature code (`*72` …) delete of call flow rows | full scan of `callflows` (271 rows; the old table had no index either). Only when a code is dialled, not per call |


### Production mode, 2026-12-07

Live stack (`compose.prod.yaml`) on this Mac, empty database, over HTTPS through Caddy, 2 processes × 5 threads.

| What | Result |
|---|---|
| 16 main pages (users, devices, rates, DIDs, providers, LCR, emails, settings, stats …) | server time 0.04–0.40 s each |
| Start page (dashboard) | about 0.4 s (first load after start up to 1.1 s) |
| Web app image | 600 MB |

With the empty database these times show the setup works; times with real data are in the sections above.

### Daily server backup, 2026-12-07

| What | Result |
|---|---|
| Full backup of the copy of the old data (1.5 M calls) | 24 s, 96 MB compressed (the app's own backup: 1 min 40 s, 55 MB bz2) |
| `bench-route` device 75, 500 runs: before / during / after the backup | median 2.02 / 2.27 / 1.98 ms, p95 2.8 / 2.9 / 2.8 ms (no locks, calls not held up) |
| Restore with stop and start of all services (empty database) | 23 s |

### SIP password guard, 2026-12-07

The engine now also listens to Asterisk's security events (one extra AMI connection, no database work
until an address reaches the limit). Call decision (`bench-route`, 500 runs) with the guard running:
median 1.95 ms, p95 2.46 ms (before: about 2.0 ms). The server firewall (nftables, a few rules on
incoming packets) is in the Linux kernel and adds no measurable time.

### Two slow all-time reports, 2026-12-08

Both were 1.6–2.3 s (rows 63–64 above). No index added; the pages now skip work they did not need.
Timings: development mode, copy of the old data (1.5 M calls), 3 loads each.

| Page | Before | After | Change |
|---|---|---|---|
| Statistics → First activity | 1.6–2.1 s | 0.27–0.43 s | The page first counted every customer who ever called (3.7 s query when not cached) only to see whether any "first call" date was missing. Now it asks "is one missing?", which stops at the first one: 0.009 s, all three tables read by index (`EXPLAIN`: users, `actions.user_id_index`, `calls.user_id_index`). The page shows the same list. |
| Statistics → Resellers | 1.7–2.3 s | 0.26–0.30 s | Calls per reseller (all 1.5 M calls grouped) is only shown next to listed resellers; with no resellers (as now) it is not counted. **With resellers it is still about 1.7 s**, as before. |

### Location rules page, 2026-12-08

Found by timing every page after the rebrand (dev mode, real old data):

| Page | Before | After |
|---|---|---|
| Settings → Locations → rules (`/locations/location_rules`) | 1.44 s, 619 database queries | 0.47–0.59 s, 33 queries |

Each rule loaded its rate, LCR and phone owner one by one; they are now loaded together with the rules.
The page shows exactly the same content (compared before and after).

Left as they are:

- Location rules → bulk edit: about 1.5 s in dev mode. A rarely used edit form (1.2 MB of HTML,
  one phone list per rule); production mode is faster.
- DIDs list: 1.2–1.3 s in dev mode only; 0.37–0.50 s in production mode (measured 2026-12-07).

## Load test on the live server, 2026-12-10

`scripts/load-test-live.sh RATE TALK_MS SECONDS` on the live server (5.75.244.191: 2 cores Xeon
2.0 GHz, 3.8 GB memory), same kind of calls as the 2026-12-04 laptop test: 50 test customers, full
call with password, routing, ringing, answer, 10.5 s talk, hang-up, call history row, charging. The
test phones and pretend provider run on the same server (about 0.4 of a core at 20 calls/s), and the
test sends no audio, so real calls with audio cost Asterisk more.

| Test | Calls | Most at once | Failed | Call setup median / p95 / p99 | Routing step median / p95 / max | Server CPU (2 cores) median / max | Peak CPU (% of one core): Asterisk, engine, MySQL |
|---|---|---|---|---|---|---|---|
| 20 calls/s, 60 s | 1,200 | **219** | 3 | 36 / 492 / 3,552 ms | 12 / 80 / 303 ms | 75 / 100 % | 60, 23, 45 |
| Old peak: 26 calls/s, 60 s | 1,560 | 472 (calls ending late) | **118** | 648 ms / 31.6 s / 31.9 s | 24 / 169 / 492 ms | 79 / 100 % | 74, 26, 46 |
| **After the network change below:** 20 calls/s, 60 s | 1,200 | 212 | **0** | 38 / 96 / 160 ms (max 245) | 14 / 40 / 93 ms | 66 / 87 % | 51, 24, 40 |
| **After the network change:** old peak 26 calls/s, 60 s | 1,560 | **295** | **0** | 48 / 365 / 912 ms (max 1.3 s) | 16 / 118 / 367 ms | 80 / 100 % | 70, 28, 49 |

Checked in every run: balances went down by exactly the sum of the call prices; no Asterisk channels
left; every test row removed; the owner's own customer, phones and local calls unchanged.

What it means:
- **Asterisk on the server's own network (same day).** Docker published the 3,000 audio ports one
  rule at a time, so every Asterisk start took about 10 minutes and a Docker restart about 20, and
  every SIP and audio packet went through Docker's address translation. Asterisk now runs with
  `network_mode: host` in `compose.prod.yaml` (development on the Mac keeps the Docker network).
  Restart now takes **1 s**, rebuilding the container **11 s**. It also made calls cheaper: at
  20 calls/s no call failed (3 before), p95 setup went from 492 to 96 ms, and Asterisk peaked at
  51 % of a core instead of 60 %. The server firewall (`scripts/server-firewall.sh`) still lets in
  only SIP and audio; the Asterisk control port (5038) and engine port (4573) were checked closed from
  the internet. Test calls (`scripts/test-live-call.sh`) all pass after the change.
- **This 2-core server now carries the old peak**: 26 new calls per second, 295 at once (old: 274),
  no failures, billing exact. But the processor reaches 100 % at moments, so there is no spare room:
  real calls with audio cost Asterisk more. The old server was much bigger (Asterisk at 161.6 % of a
  core was 10.7 % of the whole machine, so about 16 cores) and used 1.6 cores for 274 calls; the new
  Asterisk uses 0.7 of a core for 295. Before real traffic nears 200 calls at once, move to at least
  4 cores and 8 GB memory (the laptop test showed 50 per second / 578 at once with enough processor,
  twice the old peak).
- Fixed on the way: Docker gives containers a limit of 1,024 open files; Asterisk stopped at about
  100 calls at once ("Too many open files"). Asterisk and the engine now get 65,536 (`ulimits` in
  `compose.prod.yaml` and `compose.yaml`).
- The firewall (old MOR rule) rejects more than 20 SIP INVITEs per second from one IP address. A
  call that needs a password sends 2, so one address (one customer PBX or one provider) can start at
  most about 10 such calls per second, or 20 with IP login. Same as the old server. The test spreads
  its calls over several internal test addresses for that reason.
