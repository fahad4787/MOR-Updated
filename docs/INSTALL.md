# Live server install (fresh, empty database)

The live system starts empty (owner, 2026-12-07): the owner's own product, nothing from the old
server. This guide is built and tested on this Mac first, then followed on the live server.
Status: ✅ done · 🔵 in progress · ⏳ to do.

## 1. Empty database ✅ (built and tested on this Mac 2026-12-07)

Product name **Ring.Guru**, company **Fixelcloud** (owner, 2026-12-07): install uses these as the
browser title, the company name that signs emails, and the copyright line.

| File | What |
|---|---|
| `db/fresh/make-fresh.sh` | Builds the empty database from this project and saves it as `db/fresh/fresh-install.sql.gz` (about 300 KB). Stops if any old company name or address, or the word Kolmisoft, is still in it, and checks the index count |
| `db/fresh/build.sql` | What goes in (used by make-fresh.sh) |
| `db/fresh/install.sh` | Loads it into a new, empty database and sets the admin password and names |

Install (on the live server, once):

```bash
ADMIN_PASSWORD='…' AMI_SECRET='…' SIP_PUBLIC_ADDRESS=<server IP> db/fresh/install.sh mor
```

`PRODUCT_NAME` (default Ring.Guru) and `COMPANY_NAME` (default Fixelcloud) can be changed the same
way. The script refuses to touch a database that already has tables.

**Tested here** on a second database with a second copy of the web app and the call engine:
178 tables and 429 indexes (the same as development); only the admin user, one empty tariff and one
LCR; no old company names, email addresses or outside IP addresses. Log-in works, 16 main pages open
(users, phones, tariffs, calls, LCRs, providers, DIDs, settings, emails, payments, …), a new customer
and a phone were added through the normal forms, and a test call was answered and billed correctly
(4 seconds at 0.02/min, balance reduced). The test database was deleted afterwards.

Logo: a simple Ring.Guru logo (`web/public/images/logo/ringguru_logo.png`, 2026-12-07); a real one
can be uploaded in Settings → Setup. Still to do later: some page texts still say MOR (rebrand, owner to decide).

What it contains:

- **Structure:** all 178 tables with every index, exactly as the new web app and call engine use them
  (old structure plus our changes). No rows.
- **Built-in lists only** (same for every MOR install, no customer data):
  destinations and destination groups, directions (countries), blocked-countries list, currencies,
  codecs, device types, provider types, hang-up cause texts, time zones, feature codes
  (`pbxfunctions`), staff roles and permissions (`roles`, `rights`, `role_rights`, `acc_*`),
  translations.
- **Basic settings** (`conflines`): the defaults the app needs, checked one by one. Company name,
  email account, old server addresses, Kolmisoft links and any passwords are left out.
- **First admin:** user `admin` with a password set at install from `.env` (never a default).
- Left out: users, phones, rates, tariffs, providers, DIDs, payments, invoices, calls, voicemail,
  logs, server load history.

Test here: load it into a second database, run the web app and engine on it, log in, add a test
customer, phone, rate and provider, make a test call, check the bill.

## 2. Production mode ✅ (built and tested on this Mac 2026-12-07)

Start on the live server (from the project folder, with `.env` filled in):

    docker compose -f compose.prod.yaml up -d --build

Files:

| File | What |
|---|---|
| `compose.prod.yaml` | Live stack (name `ringguru`): MySQL, memcached, web, Caddy, engine, firewall, load stats, Asterisk |
| `docker/web/Dockerfile.prod` | Web app image: code and gems built in, page files prepared once, production mode, runs as a normal user |
| `docker/caddy/Caddyfile` | HTTPS front door: free certificate from Let's Encrypt, renewed by itself; http:// goes on to https:// |

What is different from development:

- Web app in production mode (no debug screens, page files cached by browsers), behind HTTPS.
  Login cookie only over HTTPS and not readable by page scripts.
- Only web (80, 443), SIP (5060) and call audio (`RTP_PORTS`) are open to the outside. MySQL only
  on the server itself (127.0.0.1:3307, for the firewall helper and backups).
- The engine's web jobs (hourly, daily, monthly actions, phone lines) work only from inside the
  server; from the internet they answer "Not found".
- Every finished call is written to disk at once (`innodb_flush_log_at_trx_commit=1`).
- Everything restarts after a crash or reboot; Docker logs are limited to 5 × 20 MB per service.
- Live defaults: old calls archived, old load stats deleted, firewall on.

`.env` values (never committed):

| Needed | What |
|---|---|
| `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `AMI_SECRET` | Strong, random passwords |
| `SECRET_KEY_BASE` | Random key for login cookies (`openssl rand -hex 64`) |
| `MOR_WEB_HOST` | Web address, e.g. `billing.example.com` (DNS must point at the server) |
| `SIP_PUBLIC_ADDRESS` | Public IP address of the server |
| `MOR_MAIL_MODE` | `smtp` on the live server |

| Optional | Default |
|---|---|
| `HTTP_PORT`, `HTTPS_PORT` | 80, 443 |
| `RTP_PORTS` | 10000-12999 |
| `WEB_PROCESSES`, `WEB_THREADS` | 2, 5 (10 pages at the same time) |
| `SIP_BIND`, `SIP_LOCAL_NETS` | 0.0.0.0, Docker network + 127.0.0.0/8 |
| `ARCHIVE_OLD_CALLS`, `LOADSTATS_DELETE`, `FIREWALL_MODE` | on, on, on |
| `VOICEMAIL_FROM_EMAIL`, `VOICEMAIL_FROM_NAME` | empty, Ring.Guru |
| `MOR_SMTP_*`, `MOR_MAIL_TEST_TO` | for voicemail emails (see `scripts/set-email.sh`) |

On the Linux server, put `{"userland-proxy": false}` in `/etc/docker/daemon.json` (then restart
Docker). Without it the app sees Docker's address instead of the real visitor's (wrong IP in the
action log and the firewall), and the large call audio port range starts slowly.

Tested here (live stack with the empty database, `localhost` with Caddy's own local certificate):
all containers healthy; login page over HTTPS; http goes on to https; engine jobs blocked from
outside but reachable for the engine; 16 main pages open with no JavaScript errors and no missing
files (server time 0.04–0.40 s); Asterisk answers SIP on port 5060; a backup from Settings works.

Test calls through this stack (2026-12-08): `scripts/test-live-call.sh` (section 5) passed 8 runs in a
row on a fresh install: answered call billed correctly (customer 0.02/min, provider 0.01/min, balance
lowered), a number without a price refused (code 203), a customer with balance 0 refused (code 211),
and the call shown in the web app's Last calls page (0.65 s). Engine route decision about 5 ms per call.

Not tested yet: a real Let's Encrypt certificate (needs the domain), real call audio, a real provider
and phone, real visitor IPs (Docker on the Mac always shows its own address).

## 3. Daily backups ✅ (built and tested on this Mac 2026-12-07)

Service `backup` in `compose.prod.yaml` (`docker/backup/`). Every day at `BACKUP_TIME` it saves into
`BACKUP_DIR` on the server, one folder per day (e.g. `2026-12-07_0330`):

| File | What |
|---|---|
| `db.sql.gz` | The whole database, taken while calls go on (no locks) |
| `files.tar.gz` | Voicemail, uploaded logo, invoice templates, HTTPS certificates, `.env` |
| `SHA256SUMS` | Checksums: a damaged backup is noticed before it is used |

- Kept `BACKUP_KEEP_DAYS` (14) days on the server; the newest 3 are always kept.
- With `BACKUP_REMOTE` set, every backup is also copied to an outside place (S3, Backblaze, Google
  Drive, a storage box, another server ...) and kept there `BACKUP_REMOTE_KEEP_DAYS` (30) days. Set up:
  `docker/backup/rclone/README.md` (with encryption, so the outside copy cannot be read by others).
  The outside copy is only added to and aged out, never mirrored, so a lost server disk cannot empty it.
- If a backup fails (database not reachable, disk full, damaged file), the reason is in
  `docker compose -f compose.prod.yaml logs backup` and the container shows as "unhealthy" in
  `docker compose -f compose.prod.yaml ps`. It also turns unhealthy when no backup worked for 26 hours.
- The app's own backups (Settings -> Backups, automatic one every night, keeps 3) still work as before;
  they hold only the database and stay on the server. The nightly server backup is the full one.

| Setting in `.env` | Default |
|---|---|
| `BACKUP_DIR` | `/var/backups/ringguru` |
| `BACKUP_TIME`, `BACKUP_TZ` | `03:30`, `UTC` |
| `BACKUP_KEEP_DAYS`, `BACKUP_REMOTE_KEEP_DAYS` | 14, 30 |
| `BACKUP_REMOTE` | empty (no outside copy) |

Commands (on the server, in the project folder):

    docker compose -f compose.prod.yaml exec backup backup.sh now     # back up now
    scripts/restore-server.sh                                         # list backups
    scripts/restore-server.sh 2026-12-07_0330                         # put one back

A restore asks to type RESTORE, first saves the current state (`..._before-restore`, so it can be
undone), stops calls and the web app, loads the database and files, then starts everything again.
A backup that is only in the outside place is fetched first. `.env` is never overwritten.

Tested here (live stack, empty database): backup and outside copy; change data, voicemail and logo,
then restore: all three back as before, a table added after the backup gone, triggers back, login
works, services healthy (23 s in all). Daily timer ran at the set minute; backups older than 14 days
deleted; a damaged backup is refused ("nothing changed"); a wrong database password shows the
reason and marks the backup as failed. Full-size copy of the old data: 24 s, 96 MB; call routing
during the backup median 2.3 ms (2.0 ms without).

Not tested yet: a real outside place (tested with a second folder; needs the owner's storage) and
encryption (`crypt`).

## 4. Firewall ✅ (built and tested here 2026-12-07)

Two parts:

| Part | What it does | How |
|---|---|---|
| Server firewall (new) | From the internet only these are open: SSH, web (80, 443), SIP 5060 (UDP and TCP), call audio (`RTP_PORTS`, default 10000-12999). Everything else is dropped. New SSH connections: at most 6 per minute from one address (password guessing becomes useless) | `sudo scripts/server-firewall.sh on` once on the server |
| Call firewall (built 2026-12-04, `docs/JOBS.md`) | Settings → Blocked IPs, at most 20 call attempts per second per address, phones with a fixed IP never blocked | Starts by itself (container `firewall`) |
| SIP password guard (new, part of the engine) | An address with 20 failed SIP logins (wrong phone name or password) within 10 minutes is added to **Settings → Blocked IPs** with the reason `MOR-SIP-PASSWORD-GUESSING` and cut off within 15 s. **Unblock** on that page lets it in again. Never blocked: phones with a fixed IP and private networks (office, Docker) | Starts by itself |

Server firewall commands (run as root in the project folder):

```bash
sudo scripts/server-firewall.sh on       # switch on; asks you to test a NEW SSH login within 2 minutes, else goes back
sudo scripts/server-firewall.sh status   # rules and how many packets each one counted
sudo scripts/server-firewall.sh off      # switch off
```

- `on` checks the rules before loading them (a mistake changes nothing), refuses to run when Ubuntu's
  `ufw` is on (two firewalls confuse each other), and installs a small service so the rules come back
  after every restart of the server.
- `.env` settings (optional): `SSH_ALLOW_FROM="203.0.113.5, 198.51.100.0/24"` allows SSH only from these
  addresses (safest; empty = from everywhere); `SSH_PORT` if SSH is not on its usual port.
- The web ports are published by Docker; `compose.prod.yaml` publishes only those, and MySQL only on the
  server itself. Asterisk runs on the server's own network (`network_mode: host`), so SIP and call
  audio go straight to it (Docker publishing 3,000 audio ports made each Asterisk start take about
  10 minutes). It also listens on its control port 5038 and reaches the engine on 4573 internally;
  this firewall keeps both closed from the internet, so keep it on.
- SIP guard settings in `.env`: `SIP_GUARD` (`on`/`off`), `SIP_GUARD_LIMIT` (20), `SIP_GUARD_MINUTES` (10),
  `SIP_GUARD_TRUST` (addresses never blocked; default private networks). The old server had no such
  protection (no fail2ban).
- Not done (optional, owner's choice): SIP only from the provider's and customers' addresses. With
  customers on changing home addresses this would lock them out, so it stays open with the guard above.

Tested on this Mac:

| Test | Result |
|---|---|
| Server firewall in a test Ubuntu 24.04 machine | Before: all ports open. After: SSH, 80, 443, 5060 open; 3307 and 9999 closed; call audio port gets data, other UDP dropped |
| SSH burst from one address | 5 connections fine, then dropped |
| `SSH_ALLOW_FROM` | Address not on the list refused, address on the list allowed |
| `off` | All ports open again |
| SIP guard with the real Asterisk (limit set to 5 for the test) | 5 failed logins → engine blocked the address, listed on Blocked IPs with the reason and an Unblock button; the address then got no answer at all |
| Unblock on the page | Next round the address is answered again; it can be blocked again by a new series |
| Private address with default settings | 25 failed logins, not blocked |
| Call routing speed | Median 1.95 ms (before: about 2.0 ms) |

Not tested here: the start-up service of the server firewall (the test machine had no systemd) and the
2-minute SSH safety question on a real server: test both on the live server, with a second SSH window open.

## 5. Install on the server ✅ (scripts built and tested here 2026-12-08)

You need: a server with Ubuntu 24.04 (at least 2 CPUs, 4 GB RAM, 40 GB disk), root SSH access, and a
web address (e.g. `billing.example.com`) whose DNS points at the server's IP.

**On the Mac**, copy the project to the server (into `/opt/ringguru`):

```bash
scripts/copy-to-server.sh root@<server IP>
```

**On the server**:

```bash
cd /opt/ringguru && sudo scripts/server-install.sh
```

It asks for the web address and the server's public IP (it suggests one), then does everything else:

1. Installs Docker from Docker's own packages, and sets `userland-proxy: false`.
2. Writes `.env` with new random passwords (only root can read it).
3. Builds the images. The first time this takes 15–30 minutes, because Asterisk is compiled.
4. Loads the empty database with the first admin, and shows the admin password **once**: write it
   down and change it after the first login.
5. Starts everything and waits until all parts are healthy.
6. Offers to switch on the server firewall (section 4).

**Updates** use the same two commands: copy, then run `server-install.sh` again. A second run keeps
`.env`, never touches a database that already has data, rebuilds what changed and restarts it (9 s
when nothing changed).

`copy-to-server.sh` copies the project's own files (about 35 MB) and the empty database. It never copies
`.env`, `reference/`, the old database dump, logs or Mac leftover files.

After the install:

1. Log in at `https://<web address>` as `admin`.
2. Email: put the `MOR_SMTP_*` lines into `.env` and set `MOR_MAIL_MODE=smtp`. Then run
   `scripts/set-email.sh` and `docker compose -f compose.prod.yaml up -d`.
3. Outside backup place (`BACKUP_REMOTE`, section 3).
4. Check calls work before the provider is in: `sudo scripts/test-live-call.sh`. It adds a test
   customer, phone and pretend provider for a few seconds, makes 3 calls (one answered and billed, one
   with no price, one with balance 0), checks the price, balance and call history, then removes
   everything again. Takes about 30 s; ends with "All test calls worked."
5. Add the provider, then make the first test calls (`docs/GO-LIVE.md` item 12).
6. Alerts: the install already switched them on. Run `sudo scripts/server-alerts.sh test` once email
   works, to see that the alert email arrives (section 6).

Tested on a fresh Ubuntu 24.04 test machine (steps 1–2):

- Docker 29 and Compose installed, the Docker setting written, `.env` made with all 7 values.
- If no public IP can be found, or only a private one and nobody is there to answer, it stops with a
  clear message instead of guessing.

Tested on this Mac, from a fresh copy made with `copy-to-server.sh` (steps 2–5, address `localhost`):

- Built and started in 6 minutes, with images already cached here.
- Empty database: 178 tables, 1 user (admin), company Fixelcloud.
- All parts healthy; http sends visitors on to https.
- Admin login over HTTPS works; main page, users and phones open (0.08–0.40 s).
- The SIP guard connected to Asterisk.
- A second run changed nothing (`.env`, database and admin password all the same).

Found and fixed while testing:

- Two files the web app needs were git-ignored by mistake, so a copy from git would have broken the
  web app:
  - `web/config/database.yml`: it only reads the environment and holds no passwords.
  - the Recordings page templates (`web/app/views/recordings`): the rule meant for call recordings
    also hid them.
- The empty database `db/fresh/fresh-install.sql.gz` is still git-ignored, so the copy script adds it
  itself. Whether to keep it in git is the owner's call; it holds no customer data.

Not tested yet: the full install on a real server (Docker on a real machine, the first Asterisk build
there, a real certificate, the firewall question over a real SSH login) and `set-email.sh` on the live
stack. On the Mac, Asterisk needs about 3 minutes to start because of Docker's slow port handling there;
on Linux with `userland-proxy: false` it should start in seconds.

### Live server (installed 2026-12-09)

- Server: `5.75.244.191`, Ubuntu 24.04.5, 2 CPUs, 3.7 GB memory, 38 GB disk. Project in `/opt/ringguru`.
- Login: `ssh root@5.75.244.191`, with this Mac's SSH key (no password needed).
- Web: https://5.75.244.191 for now. The browser warns once, because there is no web address yet:
  click "Advanced" → "Proceed". Login `admin`. The first admin password is only on the server:
  `ssh root@5.75.244.191 cat /root/ringguru-admin-password.txt`. Change it after the first login, then
  delete that file.
- When the web address exists (DNS A record → `5.75.244.191`): set `MOR_WEB_HOST=<address>` in
  `/opt/ringguru/.env`, then `docker compose -f compose.prod.yaml up -d`. The real certificate comes
  by itself within a minute.
- Added by hand: a 2 GB swap file (`/swapfile`), so building Asterisk cannot run out of memory on 4 GB.

What was done and checked:

- Install took about 25 minutes, mostly compiling Asterisk. All 9 parts are running and healthy.
- Firewall on, tested with a new SSH login (with an automatic undo after 3 minutes, cancelled once the
  login worked). From outside, only SSH (22), web (80, 443) and SIP answer; the database and internal
  ports are closed. SIP answers over UDP (phones and providers use UDP; TCP 5060 is reserved but
  unused).
- Test calls: `scripts/test-live-call.sh` passed 6 times in a row (13 checks each, nothing left behind).
- Admin login over HTTPS works. Main pages open in 0.10–0.36 s.
- Alerts: checked every 5 minutes, all checks pass (no `ALERT_EMAIL` yet, so problems only go to the
  log).
- Backup made by hand: OK in 2 s. The nightly one runs by itself.
- Within minutes, internet robots were trying SIP passwords; the SIP guard blocked 2 addresses by
  itself.

Fixed on the way (also in the project):

- HTTPS did not answer on a bare IP, because browsers send no name then. `docker/caddy/Caddyfile` now
  has `default_sni`.
- `scripts/test-live-call.sh` sometimes stopped with "did not load the test phone" while the phone was
  loaded: `grep -q` closed the pipe early. Fixed there and in the alerts and firewall scripts.

## 6. Alerts ✅ (built and tested here 2026-12-08)

The live server checks itself every 5 minutes and sends an email when something is wrong, and one
more when it is fine again. The install (section 5, step 7) switches this on and asks for the address.

**Setting** in `.env`: `ALERT_EMAIL=you@example.com` (several addresses: comma separated). Optional:
`ALERT_DISK_PERCENT` (default 85) and `ALERT_REPEAT_HOURS` (default 12). The emails go out like all
others (`MOR_MAIL_MODE`, `MOR_SMTP_*`); with `MOR_MAIL_MODE=file` they are only saved in
`/var/lib/ringguru-alerts/mail`.

What is checked:

| Check | Email when |
|---|---|
| Disk | the server disk or the backup folder is fuller than 85 % |
| Parts | a part of the system (database, web, Asterisk, call engine, backup, ...) has stopped or is unhealthy |
| Web | the login page does not answer |
| Backup | the last nightly backup failed, or there was no backup in the last 26 hours |

A problem must be seen at 2 checks in a row (about 10 minutes) before an email goes out, so a short
restart or update does not wake anybody. While a problem lasts, the email is repeated every 12 hours.

Commands (on the server, in `/opt/ringguru`):

```bash
sudo scripts/server-alerts.sh test
```

sends a test alert now. Others: `on` (check every 5 minutes, also after a reboot), `off`, `check` (check
once and print what was found), `status` (problems at the last check). Log: `/var/log/ringguru-alerts.log`.

What to do when an alert comes:

- **Disk almost full**: old backups are in `/var/backups/ringguru` (kept 14 days); `docker system prune`
  removes old images after updates.
- **Part stopped**: `docker compose -f compose.prod.yaml ps` shows which; `docker compose -f
  compose.prod.yaml up -d` starts it again; its log: `docker compose -f compose.prod.yaml logs <part>`.
- **Web not answering**: the same, for the `web` and `proxy` parts.
- **Backup failed**: the reason is in the email; section 3.

Tested on this Mac against the live setup (mail mode `file`): a nearly full disk, a stopped part, the
web page not answering, and a failed backup each gave one email after the second check and nothing
after the first; the "OK again" email came after each was fixed; the test alert works. Not tested yet:
the 5-minute timer (cron) on the real server, a real email through the mail account, the "no backup in
26 hours" case and the 12-hour repeat (both only by reading the script).
