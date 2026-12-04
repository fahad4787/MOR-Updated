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

The menus for these are not ported. To bring one back: trace it in the old system with the
`mor-trace` skill, then add it as a normal step in `docs/PLAN.md`.
