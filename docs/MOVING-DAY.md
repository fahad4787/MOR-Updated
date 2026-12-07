# Moving day plan (no longer used)

> **Not used (owner, 2026-12-07):** the live system starts empty as the owner's own product.
> Nothing moves from the old server. Kept only as a record. Live setup: `docs/INSTALL.md`.

How customers move from the old server to the new one, with a way back. Practise it once on the new
server before the real day (step B). Items to get or decide first: `docs/GO-LIVE.md`.

**Important: the database copy we work with ends on 2024-10-20** (last call in `mordb.sql`), but the
old server is still in use. Every customer, balance, payment and call since then is only on the old
server. On moving day a **fresh copy** is taken from the old server; nothing from this Mac's test
copy (test phones 900001…, test payments, test invoices) goes to the live server.

## When

Quietest time on the old server (calls per hour, average of 20 Sep – 18 Oct 2024, server clock):

| Hours | Calls per hour |
|---|---|
| 06:00 – 12:00 | 2 – 4 |
| 03:00 – 06:00, 12:00 – 13:00 | 25 – 60 |
| 14:00 – 22:00 (busiest 18:00) | 1,000 – 2,150 |

Sunday has the fewest calls (about 400 a day; weekdays about 17,000 – 23,000).
**Suggested: Sunday, 07:00 – 10:00 (old server clock).** Calls are cut for about 15–30 minutes.

## A. Before (days or weeks ahead)

1. New server ready: Ubuntu 24.04, Docker, this project, settings for the live server (`.env`,
   `SIP_PUBLIC_ADDRESS`, `SIP_LOCAL_NETS`, `RTP_PORTS`, `MOR_MAIL_MODE=smtp`, `ARCHIVE_OLD_CALLS=on`),
   web interface in production mode with HTTPS, firewall on, strong admin passwords.
2. Hosting company: confirm the old server's IP addresses (main IP and the second one) can be moved
   to the new server, and how long it takes. Phones connect to these IPs (`docs/GO-LIVE.md` item 4).
3. Lower the "TTL" of the web address in DNS to 5 minutes, one day before (faster switch).
4. Tell customers: date, time, "calls may drop for up to 30 minutes".

## B. Practice run (on the new server, old server keeps working)

1. Take a copy of the old database (`mysqldump --single-transaction`, no stop needed) and copy it
   to the new server. Note how long the dump and the copy take.
2. Import it: `scripts/import-dump.sh <file>` (this Mac: 2 min 47 s for 1.2 GB), then `scripts/set-email.sh`. Note the time.
3. Check: all 177 tables, row counts against the old server (`scripts/table-usage.sh`), log in,
   main pages (`scripts/smoke-pages.sh`).
4. Test calls with the test provider and test phones only (other providers switched off in the copy).
5. Write down the total time. Moving day takes about the same plus the IP move.

## C. Moving day

| # | Step | Who | Check |
|---|---|---|---|
| 1 | Staff stop entering payments and changes in the old web interface | Owner | — |
| 2 | Stop calls on the old server: stop Asterisk (`service asterisk stop`) | Us | No active calls |
| 3 | Fresh database copy from the old server (`mysqldump --single-transaction`), copy to the new server | Us | File size about as in the practice run |
| 4 | Import on the new server (`scripts/import-dump.sh`), then `scripts/set-email.sh` (our email account instead of the old mailbox) | Us | 177 tables, last call time = time of step 2 |
| 5 | Move the IP addresses to the new server (or point providers and DIDs to the new IP) | Hosting / owner | New server answers on the old IPs |
| 6 | Point the web address to the new server | Owner | Admin page opens with HTTPS |
| 7 | Start the new system: engine, Asterisk, web, jobs (switch on the go-live settings) | Us | `docker compose ps`: all running |
| 8 | Checks: phones logging in (count on the "Devices" page grows), one test call out, one call to one of our numbers, balance went down by the call price, call in "Last calls" | Us + owner | All OK |
| 9 | Watch for the first hours: failed calls, Asterisk warnings, active calls, provider errors | Us | Failed calls not higher than usual |

## D. Way back (if something serious goes wrong)

Decide within the first hours. Old server is **not changed** on moving day (only Asterisk stopped),
so going back is quick:

1. Stop the new system's Asterisk.
2. Move the IP addresses back to the old server (and the web address).
3. Start Asterisk on the old server.
4. Calls and payments made on the new server in the meantime: copy those rows (`calls`, `payments`,
   balance changes) back into the old database. The tables have the same layout, so this is a
   plain export and import of the rows newer than the move.

Keep the old server running, untouched, for at least 30 days after the move.
