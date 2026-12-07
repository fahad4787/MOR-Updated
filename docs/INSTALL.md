# Live server install (fresh, empty database)

The live system starts empty (owner, 2026-12-07): the owner's own product, nothing from the old
server. This guide is built and tested on this Mac first, then followed on the live server.
Status: ✅ done · 🔵 in progress · ⏳ to do.

## 1. Empty database ✅ (built and tested on this Mac 2026-12-07)

Product name **Ring.Guru**, company **Fixelcloud** (owner, 2026-12-07): install uses these as the
browser title, the company name that signs emails, and the copyright line.

| File | What |
|---|---|
| `db/fresh/make-fresh.sh` | Builds the empty database from this project and saves it as `db/fresh/fresh-install.sql.gz` (about 300 KB). Stops if any old company name or address is still in it, and checks the index count |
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

Still to do later: the web pages and logo still say MOR (rebrand to Ring.Guru, see `docs/GO-LIVE.md`).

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

## 2. Production mode ⏳

- Web app in production mode (precompiled pages, no debug screens), behind HTTPS (Caddy, automatic
  certificate for the web address from `docs/GO-LIVE.md` item 2).
- `compose.prod.yaml`: same services, live settings, restart on failure, MySQL not open to the internet.
- Live settings in `.env`: `MOR_MAIL_MODE=smtp`, `ARCHIVE_OLD_CALLS=on`, `LOADSTATS_DELETE` on,
  `SIP_PUBLIC_ADDRESS`, `SIP_LOCAL_NETS`, `RTP_PORTS`, strong passwords.

## 3. Daily backups ⏳

Nightly database dump plus voicemail and settings, kept 14 days on the server and copied to the
outside backup place (`docs/GO-LIVE.md` item 3). A restore is tested once.

## 4. Firewall ⏳

Open only: web (80, 443), SIP (5060 UDP/TCP, 5061 TLS if used), call audio (`RTP_PORTS`), SSH.
Optional: SIP only from the provider's and customers' addresses; fail2ban against password guessing.

## 5. Install steps on the server ⏳

Ubuntu 24.04 → Docker → copy this project → `.env` → empty database → start → first log-in →
Settings → Emails (`scripts/set-email.sh`) → provider → first test calls (`docs/GO-LIVE.md` item 12).
