# Scheduled jobs and helper programs

The old server ran these from cron (`/etc/cron.d/*`) and `/usr/local/mor`. Each one was checked
against the old data to see whether this server really uses it (2026-12-04).

## Needed

| Old job | When | What it does | Proof it is used | New home |
|---|---|---|---|---|
| `callc/monthly_actions` (web URL) | 1st of month, 00:10 | Charges monthly subscriptions | 274 subscription charges in Oct 2024 | ✅ Engine calls the web action |
| `callc/daily_actions` (web URL) | Daily | Daily subscriptions, blocks users whose `block_at` date has come, updates currency rates | Users with `block_at`; daily subscriptions | ✅ Engine calls the web action |
| `callc/hourly_actions` (web URL) | Hourly | Low-balance warning emails, automatic database backup (keeps 3) | 557 warning emails sent; 150 users have warnings on | ✅ Engine calls the web action; emails to files until SMTP is turned on |
| `mor_delete_old_calls` | Hourly at :30 | Deletes unanswered calls older than 45 days | Setting is 45 days | ✅ Engine (`engine/jobs.go`) |
| `mor_active_calls_data` | Every minute | Counts active calls into `active_calls_data` (graph on the Active calls page), keeps 2 days | Table filled every minute | ✅ Engine (`engine/jobs.go`) |
| `mor_ip_whitelist` | Every 15 min | Firewall: device IPs are never blocked; at most 20 call attempts (SIP INVITEs) per second per IP | Firewall rules on the old server (13 device IPs) | ✅ Firewall service (`engine/firewall.go`) |
| `mor_block_ip`, `mor_unblock_ip`, `mor_get_blocked_ip` | Every minute | Keeps the Blocked IPs page (`blocked_ips`) in step with the firewall | 3 blocked IPs | ✅ Firewall service (`engine/firewall.go`) |

| `mor_background_tasks` (archive) | Daily at `Archive_at` | Moves calls older than `Move_to_old_calls_older_than` (365) days into `calls_old` (Archived Calls page) | 111 tasks, all archive jobs (task 2) | ✅ Engine (`engine/archive.go`), **off on this Mac** (see below) |
| `mor_retrieve_peers` | Every minute | Writes phone registration status to `devices` and Asterisk version/uptime to `servers` | Servers page and device status column | ✅ Engine (`engine/sysstats.go`) |
| `check_temporary_tables` | Daily | Removes leftover import tables (`import_*_N`) older than 1 day | Left by rate/CDR imports | ✅ Engine, 04:30 |
| `mor_server_loadstats` | Every 10 s | Server load (CPU, MySQL, Asterisk, Ruby, disk) into `server_loadstats` (Load stats graphs) and `load_ok` / free disk on `servers` | 257k rows | ✅ `hoststats` service (`engine/sysstats.go`) |

## Not needed

| Old job | Why |
|---|---|
| `callc/monthly_balance_log` | The web action does not exist in the old app or the new one (the old cron line called a missing page over `https`, which the server did not answer) |
| `report_deviations` | Vendor report |
| `blocked_countries` | No country is blocked |
| `blacklisting_script` | No blacklist rules |
| `provider_check` | No provider has periodic check on |
| `delete_old_rates` | Setting is 0 (off) |
| `delete_old_recordings` | No recordings kept |
| `system_stats_report`, "mor date report" | Kolmisoft telemetry and licence check |
| `support_details_cleanup`, `keep_alerts_alive` | Vendor support features |

## Calls to Kolmisoft's servers (removed 2026-12-07)

The old web code asked `support.kolmisoft.com` (the vendor) for several things that needed a
Kolmisoft licence. On 2026-12-07 all of them were **removed from the code** (owner: the product must
not depend on Kolmisoft or the old project), not only switched off:

| Where | What it did | Now |
|---|---|---|
| Old calls page | Asked Kolmisoft's CRM for cloud call-archive credentials | Uses only an archive set up by hand on this system |
| Tariffs → Conversion | Kolmisoft's paid tariff conversion service | Page and menu item removed |
| Daily currency update | Exchange rates from Kolmisoft | Removed; rates are typed in by hand (Billing → Currencies). Only USD is in use |
| Crash reports | Emailed every crash to Kolmisoft (and sent it to Bugsnag) | Removed; crashes are only written to the log |
| Help links | About 160 "?" links and error notices pointing to Kolmisoft's wiki | Removed; error notices give the reason in plain words |
| Licence messages | Nag message and hang-up reason "contact Kolmisoft" | Removed (`db/migrations/009_hangup_texts.sql`) |
## How the jobs run now (built 2026-12-04)

| Job | Where | Schedule (UTC) | Tested on the real data copy |
|---|---|---|---|
| Active calls graph data | Engine, `engine/jobs.go` | Every minute | One row a minute; 2,880 rows from 2024 removed by the 2-day rule |
| Delete old not answered calls | Engine | Hourly at :30 | 626,955 calls (and all 27,224 call details) deleted in 45.7 s; next run found 0 in 3.5 s |
| `hourly_actions` | Engine calls `WEB_JOBS_URL/callc/hourly_actions` | Every hour at :00 | Runs in about 13 s (10 s of it is the old random wait) |
| `daily_actions` | Engine calls the web app | 00:00 | Runs in about 4 s; no users due for blocking |
| `monthly_actions` | Engine calls the web app | 1st of month, 00:10 | Ran; charges checked against the old server, see below |
| Auto backup (inside `hourly_actions`) | `web/bin/make_backup.sh` | At `Backup_hour` (24 = midnight) | 55 MB file with all 176 tables in about 1 min 40 s, through the app too |
| Archive old calls (background task 2) | Engine, `engine/archive.go` | Daily at `Archive_at`, stops at `Archive_till` | 75,824 calls (with 860 days) moved to `calls_old` in 8.5–12 s, task row DONE 100%, Archived Calls page showed them; moved back, full-row checksum identical |
| Drop old import tables | Engine | 04:30 daily | Only names matching `import_*_N`, older than 1 day |
| Phone status and Asterisk info | Engine (`pjsip show contacts`, `core show uptime`) | Every minute | 300 UNKNOWN (not registered), 19 Unmonitored (IP-auth), 1 UNREACHABLE; Servers page shows version 24.0.0 and uptime |
| Server load graphs | `hoststats` service (reads the host's `/proc`) | Every 10 s | Rows written; Load stats page shows today's graphs; `load_ok` uses the old limit rules |

**Archive details**: same settings as the old Archive page (`Archive_only_answered_calls`,
`Delete_Calls_instead_of_Archiving`, `Delete_Archived_Calls_older_than`). Calls move in batches of
250 using the `calldate` index, each batch in one transaction (copy to `calls_old` /
`call_details_old`, then delete), so a stop never loses or doubles a call. Migration
`db/migrations/005_archive_columns.sql` added the 8 columns the archive tables were missing
(`pai`, `did_*_billsec`, `forwarded_call_did_id`, `pcap*`); the engine warns in its log if the
tables ever differ again. Commands: `mor-engine archive-once [dry|on]`, `drop-temp-tables`, `peers`.

**Other background tasks** (CDR rerating, CDR dispute import, CDR template export, invoice
generation and recalculation) were never used on the old server (0 rows). They are shown as
"Not available yet" in the new system: the buttons refuse in plain words and nothing is created.

The web app keeps the old safety checks: a cool-down per job (a second call says "Too fast") and
the `Heartbeat_IP` setting.

**Subscription charges checked** (2026-12-04): the old server's charge of 1 Oct 2024 was taken out
inside a test transaction and done again by the new code, then everything was put back. 273 of
274 charges are the same, to the cent; none has a different price. The 1 missing charge is a
subscription deleted on 10 Oct. The 6 extra charges are for users who were topped up after 1 Oct
(most likely blocked on 1 Oct; blocked users are skipped) and one subscription whose start date is
now 7 Oct. Took 5 s for 147 users.

**Emails**: `web/bin/sendEmail` replaces the old `/usr/local/mor/sendEmail` (same options).

Settings (environment variables):

| Variable | Where | Values |
|---|---|---|
| `MOR_MAIL_MODE` | web | `file` (default: emails saved in `web/tmp/mail`, nothing sent), `test` (real sending only to the addresses in `MOR_MAIL_TEST_TO`, all else saved as files) or `smtp` (production). Set in `.env` |
| `MOR_SMTP_SERVER`, `MOR_SMTP_PORT`, `MOR_SMTP_LOGIN`, `MOR_SMTP_FROM`, `MOR_SMTP_PASSWORD` | `.env` | Sending account; `scripts/set-email.sh` writes them into Settings → Emails (run after every import) |
| `MOR_MAIL_DIR`, `MOR_SENDEMAIL` | web | Folder for saved emails; path of the email program |
| `MOR_BACKUP_SCRIPT`, `MYSQLDUMP_SSL_OPTS` | web | Backup program; TLS options for `mysqldump` |
| `MOR_IP_LOOKUP` | web | `on` sends IP addresses to ip-adress.com and place names to Google Maps (off by default) |
| `OLD_CALLS_DELETE` | engine | `on` (default, as the old server), `dry` (count only), `off` |
| `ARCHIVE_OLD_CALLS` | engine | `on` (default), `dry` (count only), `off` (**set to off on this Mac** in `compose.yaml`) |
| `LOADSTATS_DELETE` | hoststats | `off` here keeps the old graph rows; otherwise rows older than the "Delete Server Load stats older than" setting are deleted hourly |
| `HOST_PROC`, `HOST_ROOT`, `SERVER_ID` | hoststats | Where the host's `/proc` and disk are seen; which `servers` row to update |
| `WEB_JOBS_URL` | engine | Web app address for hourly/daily/monthly actions; empty = off |
| `FIREWALL_MODE` | firewall | `on` (default) changes the firewall; `dry` only logs the commands; `off` |
| `FIREWALL_PERIOD`, `FIREWALL_CPS_LIMIT`, `SIP_PORT` | firewall | Seconds between rounds (15); INVITEs per second per IP (20); SIP port (5060) |
| `SIP_GUARD`, `SIP_GUARD_LIMIT`, `SIP_GUARD_MINUTES`, `SIP_GUARD_TRUST` | engine | SIP password guard: `on`/`off`; block after 20 failed logins in 10 minutes; addresses never blocked (default private networks) |

Old bugs fixed while testing: `Cron.do_jobs` was not loaded (hourly job stopped there); the
blocked-IP country update used a column name MySQL does not allow; Rails 7 sends empty columns as
NULL, which failed on old columns without a default (payments could not be saved); email
templates used an old Rails call (the subscription report email failed).

## Firewall (built 2026-12-04)

What the old server really did (from its saved firewall rules and the four scripts):

1. At most 20 call attempts (SIP INVITEs) per second from one IP address; more are refused.
   This applies to every address, devices too.
2. IP addresses of devices with a fixed IP (13 today) are allowed and can never be blocked.
3. IP addresses added on **Settings → Blocked IPs** are dropped completely (all ports, SSH too).
   The 3 IPs blocked on the old server are blocked again.

Everything else was allowed: the old firewall did **not** stop unknown addresses from sending
calls. Asterisk and the engine refuse those calls (owner decision "keep refusing"). The old server
had no fail2ban.

New: the program `mor-engine firewall` (container `firewall`) does all of it every 15 seconds
with nftables, the firewall of current Linux (iptables is old on Ubuntu 24.04). It has its own
table `mor_firewall`, so it never touches Docker's or Ubuntu's own rules, and it changes the
firewall in one step (all or nothing). The Blocked IPs page works as before: **Block** says "IP
will be blocked in 1 minute" (now within 15 s), the list shows what the firewall really blocks,
and **Unblock** (with confirmation) removes it. Row numbers no longer change every minute, so an
Unblock click never misses its row.

Tested on this Mac (the firewall of Docker Desktop's Linux machine, not of macOS):

| Test | Result |
|---|---|
| Start | 13 device IPs allowed, the 3 old blocked IPs blocked with their reasons; page rows filled |
| Blocked test address sends SIP | 3 of 3 packets dropped, no answer |
| Unblock (page flow) | Unblocked in the next round; Asterisk answers again (3 of 3) |
| 60 call attempts per second from one address | 215 packets over the limit refused |
| 10 call attempts per second | Nothing refused |
| Block and Unblock on the web page | Works; "IP will be blocked / unblocked in 1 minute"; no console errors |
| One round | About 0.14 s, including starting the program |

Old bug fixed: the page's "IP is local" check ran `/sbin/ifconfig`, which does not exist in the
new container, so **Block** gave an error page. It now asks Ruby for the machine's addresses.

Same as before (not changed): an IP that belongs to a device can be entered as blocked, but it is
never blocked (devices come first) and does not show in the list.

New (2026-12-07): **SIP password guard** (`engine/sipguard.go`). The old server had no fail2ban.
The engine listens to Asterisk's security events (failed SIP logins); an address with 20 failures in
10 minutes is added to Blocked IPs with the reason `MOR-SIP-PASSWORD-GUESSING`, so the firewall above
drops it and the admin sees and can Unblock it on the same page. Phones with a fixed IP and private
networks are never blocked. The server's own firewall (only the needed ports open) is
`scripts/server-firewall.sh`, see `docs/INSTALL.md` section 4.

Not ported: `mor_blocked_countries.sh` (no country is blocked; it downloads country lists from
ipdeny.com).

Not ported yet: `mor_invoices` (invoice program the web app starts; never used on the old server,
see "Invoices" below), recording and packet-capture helpers.

## Backup restore (built 2026-12-04)

Settings -> Backups -> Restore runs `web/bin/make_restore.sh` (old: `/usr/local/mor/make_restore.sh`),
same arguments and the same 0 / 1 answer. Same steps as before: save the current database to
`<Backup_Folder>/restore/db_dump.sql.bz2`, then load the backup. The backups list is not in the
backups, so it stays after a restore. Log lines start with `restore:` in `web/log/db_backup.log`.

Better than before:

- The backup file is checked first; a missing or damaged file changes nothing.
- If loading stops half-way, the copy saved first is loaded back automatically.
- Only one restore at a time (a second one is refused).
- The file is unpacked on the fly, not written to disk first (disk space).
- The page asks with a clear question (which backup, what happens) and shows "Restoring the
  backup ..." while it runs. A failed restore now says so ("Backup was not restored ..."); the old
  page said "Backup was not found", which was wrong.
- Triggers in a backup name their old owner (`mor@localhost`, `root@localhost`). MySQL 8 refuses
  that unless the database user is an admin, so the restore leaves the owner out and they belong
  to the web app's database user. (The first test stopped at this point; found and fixed.)

Tests on the copy of the real data (backup of 4 Dec 2026, 55 MB, 1.53 M calls):

| Test | Result |
|---|---|
| Restore from the script | Done in 3 min 46 s (save 77 s, load 149 s); a row added after the backup is gone, row counts match, the 3 triggers are back, backups list kept |
| Second restore while one runs | Refused at once ("Another restore is running") |
| Missing file | Refused at once, nothing changed |
| Damaged file (cut-off copy) | Refused after the check (1 s), nothing changed |
| Backup that fails half-way (deletes a row, then an error) | Database loaded back from the saved copy; the deleted row is back |
| Page: Restore, then Cancel | Nothing sent |
| Page: Restore a backup with no file | "Backup was not restored ..." |
| Page: Restore the real backup | "Backup restored" after 3 min 46 s, still logged in, the "Restoring ..." note shown meanwhile, no browser errors |

Not changed: a restore runs inside the web request (as before), so the page waits for minutes.
A table that only exists in the bad backup stays after an automatic roll-back (it is harmless).

## Before going live

Outside connections switched off for development (on this Mac nothing can reach real customers or
other companies). To fix later, when the live server is set up:

| Switched off now | Setting | To fix later |
|---|---|---|
| Emails are saved as files in `web/tmp/mail`, never sent | `MOR_MAIL_MODE=file` | Set `MOR_MAIL_MODE=smtp` on the live server and change the SMTP password (it is stored in plain text in the settings) |
| IP addresses are not sent to ip-adress.com, place names not sent to Google Maps | `MOR_IP_LOOKUP` (off) | Owner to choose: a local GeoIP database, or turn the old lookup back on, or drop it |

Also:

- Archive: set `ARCHIVE_OLD_CALLS=on` on the live engine (it is `off` here so this copy keeps its
  1.5 million calls in place). Consider `LOADSTATS_DELETE` on, so the graph table stays small.
- Firewall on the live server: run the `firewall` container there too (host network, NET_ADMIN).
  Set `DB_HOST`/`DB_PORT` to where MySQL listens on that machine, `SERVER_ID` to the server's id,
  and check `nft list table inet mor_firewall` after start. SSH is not limited by it (same as
  before), so keep SSH keys-only.

## Invoices (checked 2026-12-04)

How the old server really made invoices (from its data): all 386 invoices (1 Jul to 18 Oct 2024)
are **prepaid** invoices made when staff add a manual payment (Payments -> Add manual payment, for
users with "Generate invoice" on). Each has one line "Manual Payment" for that day. Numbers are
`IN` + date + count of the day (`IN2410185`). The period invoice program `mor_invoices`
(Billing -> Invoices -> Generate / Recalculate) was **never used**: no tasks for it in
`background_tasks`, and its log only says "Waiting_tasks = 0" every minute.

**Marked "not available" (owner, 2026-12-04); rebuild later, after everything else (owner, 2026-12-05).** Until `mor_invoices` is rebuilt, the Generate and
Recalculate pages stay in the menu but show a plain notice and the button is greyed out. Before,
they created a task nobody would run and said "successfully created". Now nothing is created:
- Generate invoices, Recalculate invoices, and the recalculate button on one invoice: show the
  notice, change nothing (tested, `background_tasks` stayed at 111 rows).
- Background tasks -> Restart on an old invoice task: refused with the same notice (tested).
- Scheduled "Generate invoice" action (cron settings, none set up): writes an error to the action log
  instead of a task.
- Switch: `Invoice.generation_available?` (`web/app/models/invoice.rb`) is true once a program exists at
  `/usr/local/mor/mor_invoices`; the pages then work as before.

Manual payment invoice: works as before, nothing changed. Test: 12.34 USD for one user made
invoice `IN2612041`, same type, number format, tax copy, precision (4) and line as the old ones;
the balance went up by 12.34.

Invoice downloads (Invoice details page and Invoices list) were broken by the newer libraries
and are fixed:

| Download | Problem | Fix |
|---|---|---|
| Invoice PDF, detailed, by Caller ID, statement of account, calls/rates/profit PDFs | Font file `DejaVuSans.ttf` no longer comes with prawn | Same font file (from the old server) kept in `web/vendor/fonts` |
| Same PDFs | The old table layout library (prawn-layout) is gone; the new one uses other option names | The old table code is kept in `web/lib/pdf_gen/legacy_table.rb`, so tables look as before |
| Invoice Excel (XLSX) | Newer rubyXL: other names for the sheet and cell functions; `/tmp/mor/invoices` folder missing | Updated names in `lib/templateXL`; folder made when needed |
| Invoices list -> all invoices as ZIP | Used a `cd` program that only CentOS has | ZIP built in the web app (rubyzip), same file names inside |
| Invoices list -> CSV | Worked, but one database query per invoice (925 ms) | One query for all users (240 ms), same file |

Still not working: **"Invoice XLSX as PDF"** (Invoice details, first PDF icon, and the PDF ZIP).
The old server turned the Excel file into a PDF with LibreOffice; the new web image has no
LibreOffice (it would add about 300-400 MB). The simplified invoice PDF works. Left off for now:
the owner may move the web frontend to React or another current stack later, and the PDF / Excel
libraries (and whether LibreOffice is needed) will be chosen again then (owner, 2026-12-04).
Decided 2026-12-05: stays off until the frontend update.
