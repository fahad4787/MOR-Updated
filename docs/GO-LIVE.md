# Go-live checklist

Everything still needed before the new system goes live, besides the server and provider
(requirements for those: see the message in the chat of 2026-12-06).

**Decision (owner, 2026-12-07): the live system starts empty.** It is the owner's own product, set up
from scratch: no customers, phones, rates, payments, calls or settings come from the old server or from
the database copy on this Mac. The old database is used only for development and testing here.
Customers, rates and providers are entered fresh on the live server.
Status: ✅ done · 🔵 in progress · ⏳ to do · 👤 owner to get or decide.

## Owner to get

| # | Item | Status | Notes |
|---|---|---|---|
| 1 | Email account for sending, on this product's own domain (SMTP: a mailbox at any email host, or a service like Amazon SES / Mailgun / Brevo) | 👤 | For invoices, voicemail to email, password resets. **Not the old server's mailbox: that belongs to a separate project (owner, 2026-12-07).** On this Mac the imported test database still holds the old mailbox settings: `scripts/set-email.sh` replaces them after every import. The live server starts empty and gets only our own settings. Needs: from address, SMTP server, port 465/587, login; password only in `.env`. **For now (2026-12-07): the owner's Gmail (smtp.gmail.com, port 587, Gmail App password).** On this Mac `MOR_MAIL_MODE=test`: real sending only to the addresses in `MOR_MAIL_TEST_TO` (the Gmail itself); every other email is saved in `web/tmp/mail`. `scripts/set-email.sh` writes the `MOR_SMTP_*` values from `.env` into Settings → Emails; run it after every import. Gmail is fine for testing and a small start (limit about 500 emails a day); for go-live, a mailbox on the product's own domain is better |
| 2 | Web address for the admin page, e.g. `billing.<company domain>`, and access to the domain's DNS | 👤 | Gives the web page HTTPS (padlock) |
| 3 | Backup place outside the server (cloud storage) | 👤 | If the server dies, the data survives. Backups are ready to copy there (any S3, Backblaze, Google Drive, SFTP storage box); only the place and its login are missing |

## Owner to decide

| # | Item | Status | Notes |
|---|---|---|---|
| 4 | Server name for phones, e.g. `sip.<product domain>` | 👤 | New customers' phones connect to this name (better than a bare IP: the server can move later without changing every phone). Not needed from the old server: nothing moves (decision 2026-12-07) |
| 5 | Provider account(s) for outgoing calls and numbers (DIDs) for incoming calls | 👤 | Signed up fresh for the new product; the provider gets the new server's IP |
| 6 | Crash reports that went to Kolmisoft | ✅ | Removed 2026-12-07: crashes are only written to the web app log. An alert to our own address can be added later if wanted |
| 7 | Who looks after the server after go-live (updates, monitoring, alerts) | 👤 | Alerts are built (`docs/INSTALL.md`, section 6): which address gets them (`ALERT_EMAIL`)? |
| 8 | IP place lookup (ip-adress.com) | 👤 | Off by default (`MOR_IP_LOOKUP`). Currency rates: the Kolmisoft update was removed 2026-12-07; rates are typed in by hand (only USD is in use) |
| 13 | Name on voicemail emails (sender name and the signature under the email text) | 👤 | Likely "Ring.Guru" (product name decided 2026-12-07), to confirm. Now the test name "Voicemail Service". Set `VOICEMAIL_FROM_NAME` (and `VOICEMAIL_FROM_EMAIL`, the sending address from item 1) in `.env`. Added 2026-12-07 |

## Checks before go-live

| # | Item | Status | Notes |
|---|---|---|---|
| 9 | Owner clicks through the web interface; boss review | 👤 | http://localhost:3000 |
| 10 | Invoices: new compared with old | ✅ | Checked 2026-12-07. All 386 old invoices (Jul–Oct 2024) were made from a manual payment ("Manual Payment", one line, prepaid); 377 have exactly the payment's amount. No invoices were made from calls. The new system makes the same invoice from a payment: same fields, tax, currency, precision and number style (`IN` + date + count). Calls are not on invoices, so the call price check (99.36–100% the same) covers the money side |
| 11 | Fresh install on the live server with an **empty database** (structure and basic lists only, first admin), tested here first | 🔵 | Empty database ✅ and production mode ✅ (`compose.prod.yaml`, HTTPS) and daily backups ✅, firewall ✅ (server firewall, SIP password guard) and install scripts ✅ (`scripts/copy-to-server.sh`, `scripts/server-install.sh`) built and tested here (2026-12-07/08); still to do on the real server: run the install there. Replaces the old moving-day plan (`docs/MOVING-DAY.md`, no longer used). Guide: `docs/INSTALL.md` |
| 12 | First test: a few test accounts and real calls through the provider on the live server | ⏳ | After the server and provider are in. Before that: `sudo scripts/test-live-call.sh` checks calls and billing with a pretend provider (passes on this Mac) |

## Settings to switch on at go-live (no work, only settings)

`MOR_MAIL_MODE=smtp` (and a new SMTP password), `VOICEMAIL_FROM_EMAIL` / `VOICEMAIL_FROM_NAME` (sender and signature of voicemail emails; now a test name), `ARCHIVE_OLD_CALLS=on`, `LOADSTATS_DELETE` on,
`SIP_PUBLIC_ADDRESS`, `SIP_LOCAL_NETS`, `RTP_PORTS`, `MOR_WEB_HOST`, `SECRET_KEY_BASE` (start with `compose.prod.yaml`: production mode and HTTPS are built in; most of these are already its defaults),
strong admin passwords, firewall on, `ALERT_EMAIL` and `sudo scripts/server-alerts.sh test` (alert email arrives), `BACKUP_REMOTE` (outside backup place, `docker/backup/rclone/README.md`). Details: `docs/JOBS.md`, `docs/ENGINE.md`.

## After go-live (optional)

- New look for the web interface (after the boss review; plan in `docs/PLAN.md`)
- Online card payments (Stripe / PayPal), if wanted
