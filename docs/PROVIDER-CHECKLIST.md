# Connecting a call provider: checklist for the meeting

What is already tested on the live server (2026-12-10, `scripts/test-live-call.sh`, pretend provider):
an answered outgoing call with the right customer price and provider cost, a call to a number without
a price refused (no charge), a call with zero balance refused. Two real phones over the internet
called each other with sound, so the server's public address and audio ports work.

What only the real provider can test: their login or IP check, their number format, and audio between
their network and ours.

## Give the provider

| What | Value |
|---|---|
| Our server address (they may need to allow it) | `5.75.244.191` |
| SIP port | `5060`, UDP (TCP also open) |
| Audio (RTP) ports | UDP `10000-12999` |
| Audio codecs | G.711 a-law and u-law (also called PCMA / PCMU) |
| Key tones (DTMF) | RFC 2833 |

## Ask the provider

1. Their SIP server address (name or IP) and port.
2. How they recognise us: by our IP (`5.75.244.191`), or with a username and password (do we register?).
3. Number format they want: e.g. `441234567890`, `00441234567890` or `+441234567890`; any prefix ("tech prefix") before the number.
4. Caller ID: which number(s) we may send as caller ID, and in what format.
5. Their price list (to enter as the provider tariff) and the countries / prefixes we can call.
6. A test number that answers (e.g. a speaking clock) for the first test call.
7. If they also give us phone numbers for incoming calls (DIDs): the IP addresses those calls come from, and the number format.

## In Ring.Guru, during the meeting (same screens as the old MOR)

1. **Billing → Tariffs**: a provider tariff with their prices; a customer tariff with your selling prices.
2. **Billing → Providers → New**: their address, port, login (if any), the provider tariff.
3. **Routing → LCR**: an LCR with this provider in it.
4. **Users**: the customer gets that LCR and the customer tariff, is **not blocked**, and has balance (or is postpaid).
5. Call the provider's test number from a phone (e.g. Linphone). Check: you hear it, both sides hear each
   other, and the call appears in **Statistics → Calls** with a price.

If a call fails, the reason code in call history says why (e.g. 201 user blocked, 203 no price for
that number, 204 no provider for that number, 211 low balance). Send me a screenshot of that row.
