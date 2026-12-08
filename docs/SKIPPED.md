# Skipped features

Old MOR features we are **not** rebuilding, decided by the owner on 2026-12-04. None of them has data
on the old server, and most are outdated today. The old code stays in `reference/`, so any of them can
be added back later if needed.

| Feature | Why skipped |
|---|---|
| Calling cards (card groups, PINs) | Prepaid PIN cards ended when mobile plans and WhatsApp got cheap. No cards on the old server. |
| Vouchers | Only used to top up calling cards. Switched off on the old server. |
| Call shop | Phone booths for rent are gone. No call shop data. |
| Callback | A trick to avoid roaming charges; mobile data and apps do this now. No data. |
| Fax | Almost nobody faxes over VoIP any more. No data. |
| Old payment gateways (WebMoney, Cyberplat, old PayPal interface) | Shut down or old interfaces. All were off; every payment was entered by hand. Use Stripe or current PayPal if online payment is wanted. |
| Old device types (H.323, Skype, Zap, IAX2) | Dead technology. All 266 devices are SIP. |
| Conferences (MeetMe) | Removed from Asterisk. ConfBridge would replace it if ever needed. No data. |
| Google Maps statistics | Needs a paid map key; little value. |
| Auto-dialer (campaigns) | Robocall laws (consent rules, STIR/SHAKEN) make it risky. Only 1 old campaign with 40 numbers. |
| SMS | Old MOR SMS uses old gateways; modern SMS goes through providers like Twilio. No data. |
| Resellers | Still common in wholesale, but there are no resellers on the old server. |

Added by the owner on 2026-12-05 (phone system features). Their web pages are already ported and
still open; only the call handling behind them is not built:

| Feature | What it is | Why skipped |
|---|---|---|
| IVR menus | The recorded menu a caller hears: "press 1 for sales, 2 for support". | 1 menu exists on the old server, but no number or dial plan uses it. |
| Queues | Callers wait in line with music until a staff member is free (call centres). | 0 queues and 0 agents on the old server; its queue log has only start-up lines. |
| Quick forward numbers | A dial plan type that forwards a list of our numbers to one destination. | 1 exists, on a number that is switched off. Normal forwarding (per phone) is built. |

The menus for these are not ported. To bring one back: trace it in the old system with the
`mor-trace` skill, then add it as a normal step in `docs/PLAN.md`.

Removed on 2026-12-07 (owner: the product must not depend on Kolmisoft or the old project). These were
services of the old vendor, Kolmisoft, that only work with a Kolmisoft licence:

| Feature | Why removed |
|---|---|
| Tariff conversion (Tariffs → Conversion) | Paid Kolmisoft service. Rates are imported from the provider's file instead. |
| Automatic currency rates | Asked Kolmisoft's server every day (failed on the old server too). Rates are typed in by hand; only USD is in use. |
| Crash reports by email and Bugsnag | Sent every web app crash to Kolmisoft. Crashes stay in our own log. |
| "?" help links and "Manual" link | Pointed to Kolmisoft's online manual (about 160 links). Error messages now say the reason in plain words. |
| Licence messages | "Contact Kolmisoft" notices and the old engine's licence hang-up reason (205). The new engine has no licence. |
| Kolmisoft voice prompts for feature codes | Replaced with Asterisk's own free prompts ("call forwarding activated / de-activated", "goodbye"). |

Set aside on 2026-12-08 (owner: "skip, list them"). Never used on the old server; their pages stay and
say "not available yet", so menus look the same:

| Feature | What it is | Why skipped |
|---|---|---|
| Period invoices (Billing → Invoices → Generate / Recalculate, old program `mor_invoices`) | Makes invoices for all customers for a month from their calls. | The old server only made invoices from manual payments, and those work as before. |
| CDR rerating (CDR → Rerating) | Prices old calls again after a rate was changed. | Never run on the old server. A wrong rate can still be fixed for new calls; old calls keep their price. |
| Frozen balance while a call rings | The old engine held some money aside while a call was ringing. | The new engine checks every customer's balance every second and hangs up when the money runs out, which covers the same risk. |
