# Features the old server actually uses

Source: the imported `mordb.sql` (dump of 2024-10-20). Row counts: `scripts/table-usage.sh` →
`db/analysis/table_rows.tsv`. 93 of 177 tables hold data; 84 are empty.

This tells us what to build and test first. Features with no data are still kept (same menus as
before), but they come later and get lighter testing.

## Who uses the system

| What | Count |
|---|---|
| Admin accounts | 1 |
| Customer accounts (`user`) | 154 (1 blocked, all prepaid) |
| Resellers, accountants, partners | 0 |
| Customers who made calls in October 2024 | 45 |
| Devices (all SIP) | 266 |
| Providers (all SIP) | 14 |
| DIDs (phone numbers) | 233 (195 active, 37 free, 1 terminated) |

## Calls

| Month | Calls | Billed minutes | Charged to customers | Paid to providers |
|---|---|---|---|---|
| 2024-07 (from 1 Jul) | 102,654 | 56,135 | 3,905.67 | 3,813.80 |
| 2024-08 | 438,878 | 196,598 | 13,825.54 | 13,688.95 |
| 2024-09 | 1,182,957 | 241,611 | 17,402.07 | 17,310.12 |
| 2024-10 (to 20 Oct) | 413,298 | 89,279 | 6,207.85 | 6,143.38 |

- 2,137,787 calls in total: 1,510,832 answered, 534,255 failed, 90,952 no answer, 1,748 busy.
- All calls are outgoing calls by customers (`callertype = Outside`). None go through a reseller.
- Average call: 34 s total, 23 s talk time when answered. Many short calls, typical of wholesale
  termination traffic.

## Features in use (build and test these first)

| Feature | Evidence | Main tables |
|---|---|---|
| Wholesale termination: customers send calls, we route them to providers | 2.1 M calls, 14 providers | `calls`, `devices`, `providers`, `users` |
| Billing and rating (prepaid balance, user and provider prices) | prices on every call | `tariffs` (4 provider, 4 wholesale, 1 retail), `rates`, `ratedetails`, `destinations` (36k), `destinationgroups`, `directions` |
| LCR routing (least cost routing) | 5 LCRs, 4 LCR providers, LCR time periods | `lcrs`, `lcrproviders`, `lcr_timeperiods`, `providerrules`, `serverproviders` |
| DIDs (incoming numbers) with their own rates | 233 DIDs, 699 DID rates | `dids`, `didrates`, `callflows` (259), `dialplans` |
| Subscriptions and services (monthly charges) | 408 subscriptions, 841 subscription payments | `subscriptions`, `services`, `payments` |
| Payments (manual top-ups) | 379 manual payments, last on 2024-10-18 | `payments` |
| Invoices with taxes | 386 invoices, 583 tax rows | `invoices`, `invoicedetails`, `taxes` |
| Currencies with daily exchange rates | 132 currencies | `currencies`, `daily_currencies` |
| PBX: voicemail, ring groups, IVR, queues | 254 voicemail boxes, 15 ring groups, 1 IVR, 198 queue log rows | `voicemail_boxes`, `ringgroups`, `ivrs`, `ivr_*`, `queue_log`, `pbxfunctions` |
| Extensions and caller IDs | 6,453 dial plan lines, 110 caller IDs | `extlines`, `callerids`, `device_free_extensions` |
| Auto-dialer (campaigns) | 1 campaign, 40 numbers | `campaigns`, `adnumbers`, `adactions` |
| Security: blocked countries and IPs, fraud scores | 244 blocked countries, 3 blocked IPs | `blocked_countries`, `blocked_ips`, `bl_*_new_score` |
| Active calls screen | 2,880 samples; limit set to 500 | `active_calls_data` |
| Server load statistics | 257,815 samples (one month) | `server_loadstats` |
| Permissions (roles, rights, accountant groups) | 4,318 role rights | `roles`, `rights`, `role_rights`, `acc_*`, `simple_user_*` |
| Customer self-registration | `Registration_enabled = 1` | `users`, `addresses` |
| Translations (interface languages) | 33 | `translations`, `user_translations` |
| Background tasks, backups, action log | 111 tasks, 3 backups, 15,601 actions | `background_tasks`, `backups`, `actions` |

## Add-ons switched on (settings in `conflines`)

Turned on: Auto-dialer (`AD_Active`), Callback (`CB_Active`, `CALLB_Active`), Calling cards
(`CC_Active`), Call shop (`CS_Active`), Monitorings/alerts (`MA_Active`), PBX (`PBX_Active`),
Payment gateways (`PG_Active`), Provider billing (`PROVB_Active`), Recordings (`REC_Active`),
Resellers (`RS_Active`, `RSPRO_Active`), SMS (`SMS_Active`).

Switched on, but **no data**: calling cards, call shop, callback, resellers, SMS, recordings,
alerts. Payment gateways are on, but PayPal, WebMoney and Cyberplat are all off, and every payment
was entered by hand. Vouchers and the voicemail server are off. Ask the owner whether any of these
are still wanted before spending time on them.

Old interface version setting: `Version = Mlk X14`, database version `mor_mapped_db_version = 150`.

## Not used (no data)

Calling cards and card groups, call shop, resellers, partners, SMS, vouchers, fax, recordings,
quality routing, alerts, disputes, credit notes, call centre, conferences. These stay in the menus
(same workflows) and are ported after the features above work.

## Old menu (admin), for reference

Taken from `app/views/layouts/_*_menu*.html.erb`. The new interface keeps these names and this order.

- **Statistics:** Calls, Calls per day/hour, Country stats, Providers stats, Loss-making calls,
  DIDs stats/usage/summary, Hangup cause, Load stats, Active calls, Last calls, Graphs, Google maps,
  Faxes, System stats, Aggregate, Auto-export, Templates
- **Addons:** Advanced/Quality routing, Auto-dialer, Callback, Card groups, Call shop, Monitorings
  and Alerts, Blocking (IPs, countries, numbers, dynamic blacklisting, prefix scores), Payment
  gateways, Vouchers, PBX functions (Ring groups, Voicemail, Phonebook, Music on hold, Queues, BLF,
  IVR, Time periods), Provider billing, Recordings, Resellers, SMS
- **Settings:** Global settings, Backups, Background tasks, Currencies, Cron actions, Default
  user/device, Emails, Translations, Permissions, Payment settings, Servers, Voices
- **Billing:** Users, Devices, CLIs, Providers, LCR, Tariffs, Rates, Day setup, Destinations and
  groups, Routing, DIDs, Number pools, Dial plans, Quick forwards, Locations
- **Finances:** Payments, Invoices, Credit notes, Financial statements, Services, Subscriptions,
  Profit
- **CDR:** Import, Export, Disputes, Rerating, Old calls, Call tracing, Action log
