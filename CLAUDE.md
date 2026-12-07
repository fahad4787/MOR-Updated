# mor-next

Rebuild of the company's MOR VoIP billing switch (Kolmisoft MOR, server `switch.teleformgenie.com`)
on current software, with the same features. The owner has confirmed full rights to reuse the
old code.

## Where things are

| Path | What |
|---|---|
| `reference/` | **Read-only** symlink to `/Applications/MAMP/htdocs/mor`, a copy of the old CentOS 6.10 server |
| `reference/home/mor/` | Old web interface: Rails 4.1.5, about 164 controllers, 400 models, 2,000 views |
| `reference/etc/asterisk/` | Old Asterisk 1.8.x config; dial plan in `extensions_mor*.conf` |
| `reference/etc/mor/system.conf` | Old MOR core settings |
| `reference/var/lib/asterisk/agi-bin/` | Old helper programs (16 of 18 are compiled binaries; their C source is in `reference/mor2nd/usr/src/mor`) |
| `reference/mor2nd/` | Old server's `/usr` (Asterisk 1.8.32.8, `app_mor.so`, `/usr/local/mor` programs, MOR install source) and `/root` |
| `reference/mordb.sql` | 1.2 GB MySQL 5.6 dump, 177 tables (`calls` is about 1.2 GB of it) |
| `web/` | New web interface (old Rails app, upgraded) |
| `asterisk/` | New Asterisk 22 LTS + PJSIP config |
| `engine/` | New call engine: authorise, route, limit, rate and record calls |
| `db/` | Database import and migration scripts |
| `docker/` | Docker Compose setup for local development |
| `scripts/` | Helper scripts: `import-dump.sh` (reload the old DB), `table-usage.sh` (row counts), `peak-load.sh` (old peak load), `web-run.sh` (run a command in the web container), `set-test-admin.sh` (local admin password from `.env`), `set-email.sh` (sending email account from `.env`, run after every import), `smoke-pages.sh` (log in and time main pages), `check-browser.mjs` (open pages in Chrome, list JS errors and accessibility) |
| `compose.yaml` | Docker Compose: MySQL 8.4 on `127.0.0.1:3307`, container `mor-next-mysql-1`, database `mor` |
| `.env` | Local passwords (git-ignored, never print) |
| `docs/FEATURES.md` | Which features the old server really uses, from its data |
| `docs/PERFORMANCE.md` | Old peak load, targets, and every timing we measure |
| `docs/PLAN.md` | Roadmap and the 4-day prototype plan |
| `docs/PROGRESS.md` | Status tracker: update it after every finished step |
| `docs/JOBS.md` | Old scheduled jobs and helper programs: which are needed, and calls to Kolmisoft's servers |
| `docs/GO-LIVE.md` | Everything still needed before go-live, besides server and provider |
| `docs/MOVING-DAY.md` | Step-by-step move from the old server, with a way back |
| `docs/SKIPPED.md` | Old features we decided not to rebuild, with the reason (reminder list) |

`reference/mor2nd/` holds the old server's `/usr` and `/root` (added later). Asterisk is 1.8.32.8. The old
call engine `usr/lib/asterisk/modules/app_mor.so` is there only as a compiled file: its source
`app_mor.c` was never shipped (`usr/src/mor/mor_app/apps` says "APP NOT INCLUDED IN THIS TARBALL"). Source
code for almost all other helpers is in `usr/src/mor` (AGI helpers, `x15/scripts/mor_invoices.c`, ...).
`usr/local/rvm` is 1 GB and `usr/src` has old Asterisk builds: search narrowly.

## Target stack

- Ubuntu 24.04 LTS
- Asterisk 22 LTS (or 24 LTS if released) with PJSIP; `chan_sip` and MeetMe no longer exist
- MySQL 8
- Ruby 3.3+, Rails 7.2
- Docker Compose for local development (this Mac is Intel x86-64, 16 GB RAM, low disk space)

## Rules

- **Never modify anything under `reference/`.** Copy files into the project, then change the copy.
- **Never print secrets from `reference/`**: password hashes (`etc/shadow`, `gshadow`), SSH and SSL
  private keys, database passwords (`database.yml`, `system.conf`, `my.cnf`, `asterisk/*.conf`),
  payment gateway keys, customer personal data. Mask them as `[hidden]` when showing config.
- Never commit secrets, dumps, recordings or customer data. `.env` files hold local secrets.
- Search `reference/` narrowly (`home/mor`, `etc/asterisk`, `etc/mor`, `var/lib/asterisk/agi-bin`).
  It is about 15 GB; `var/log` and `var/lib/mysql` are huge.
- Read `mordb.sql` with streaming tools (`grep -a`, `awk`, `head -c`), never in full.
- Billing must match the old system. A pricing change is only done when it is checked against
  real records in the old `calls` table.
- Commit only when the owner asks. Never push without the owner's go-ahead.
- Disk space is limited (about 55 GB free). Check `df -h /Users` before large imports or images,
  and prune Docker images and volumes we no longer need.

## Performance (must be at least as fast as the old system)

The owner requires the same or better performance. Check it while working, not only at the end.

- **Calls come first.** Call authorisation (balance + rate + route lookup) must add well under
  100 ms to call setup. Every query the engine runs per call must use an index; check with `EXPLAIN`.
- **Capacity.** The new system must handle at least the old peak of concurrent calls and calls per
  second. Targets come from the old `calls` and `server_loadstats` tables (see `docs/PERFORMANCE.md`).
- **Keep the old indexes.** Every index in `mordb.sql` carries over to MySQL 8. Add indexes when a
  new query needs one; never drop one without checking what uses it.
- **Web pages.** Common pages (users, devices, rates, call history) load in under 1 second with the
  real data. Big lists are paginated; no loading the full `calls` table. Avoid N+1 queries
  (`includes`); keep the old memcached caching (`dalli`) where it was used.
- **Measure before and after.** When a change touches calls, billing or a large list, record the
  timing in `docs/PERFORMANCE.md`. A change that makes something slower is not done.

## User experience

- **Same workflows.** Staff and customers already know MOR. Keep the same menus, screens, field
  names and order of steps, so nobody has to relearn the system. Ask the owner before moving or
  renaming anything.
- **Better feel.** Within those workflows: faster pages, clean modern styling, works on phones and
  tablets, clear error messages in plain words, confirmation before destructive actions, loading
  indicators instead of frozen screens, readable tables with sorting and search.
- **Nothing broken.** Every ported screen is opened and used with real data before it is marked done.
  No dead links, no JavaScript errors in the browser console.
- **Accessible.** Proper labels on form fields, keyboard use, enough colour contrast.

## Working with the owner

- Explain in plain language; the owner is not a VoIP specialist.
- Keep `docs/PROGRESS.md` current; it is how the owner follows the work.
- Say what was verified and what was not.

## Finding a feature in the old system

Use the `mor-trace` skill: controller → model → views → database tables → dial plan → AGI helper.
