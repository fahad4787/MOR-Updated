# Plan

## Goal

The same features as the old MOR switch, running on Ubuntu 24.04, Asterisk 22 LTS (PJSIP),
MySQL 8 and Rails 7.2, with billing that matches the old system.

## Part 1: 4-day prototype

| Day | Work | Done when |
|---|---|---|
| 1 | Docker setup (Ubuntu 24.04 base, MySQL 8). Import `mordb.sql`. List the features this server actually uses (tables with data, settings in `conflines`). Work out the old system's load from the data (peak concurrent calls, calls per second, busiest hours) | Database loads in MySQL 8 with all old indexes; feature list in `docs/FEATURES.md`; performance targets in `docs/PERFORMANCE.md` |
| 2 | Copy the old Rails app to `web/`, upgrade to Ruby 3.3 + Rails 7.2, start it with the real data | Login, users, devices, tariffs and rates, routing, providers, call history and payments open without errors and load in under 1 second; same menus and workflows as before |
| 3 | Asterisk 22 LTS + PJSIP. Port the core dial plan. Generate PJSIP config from the devices and providers tables | A softphone registers, calls out through a provider, and the call appears in the call history |
| 4 | Simple call engine: balance check, rate lookup, call time limit, charge the call | A test call is limited by balance and charged at the right rate; authorisation time measured and recorded |

Needs from the owner: Docker Desktop running; `/usr` from the old server and `asterisk -V` before day 3.

## Part 2: after the prototype

1. Full call engine: reseller pricing, all routing (LCR) rules, edge cases. Reuse the old engine's
   source if `/usr` contains it.
2. All remaining web screens and the helper programs this server uses (callback, calling cards,
   fax-to-email, etc.).
3. Billing check: replay the old `calls` records and compare prices.
4. Load test: simulate the old peak (and 2× that) with SIPp; call setup time and web page times must
   meet the targets in `docs/PERFORMANCE.md`.
5. UX pass: every screen checked on desktop and phone, accessibility review, no console errors.
   **Owner's request (2026-12-03): when everything else works, remind the owner and decide together
   whether to update the frontend.** Today it is the old 2012-era interface: server-built Rails ERB pages
   (933 templates), Prototype.js 1.7 + script.aculo.us, two jQuery versions (1.4.2 and 1.8.3), jQuery UI 1.8,
   jqWidgets, one Flash chart (directions statistics, no longer works in browsers), plain CSS with table
   layouts, not built for phones. Recommended: modernise in place with Hotwire and modern CSS, screen by
   screen, same menus and fields. Alternative: a separate React frontend with an API (several times more work).
   **On hold (owner, 2026-12-05): the frontend stays exactly like the old one for now**, so the owner's
   boss, who knows the old MOR screens, can review the system. The modernisation below starts only after that.
   **Decided 2026-12-05: modernise in place.** Same Rails app, same menus, screens, field names and
   order of steps; each phase is checked in the browser (desktop and phone, no console errors, page
   times) before the next one starts.
   - **A. New look for every screen at once.** 65 of the screen groups share one page layout
     (`layouts/callc`) and one stylesheet (`mor.css`). New layout: phone-size setting and page
     language, the same left menu turning into a "Menu" button on phones, wide tables scroll
     sideways inside the page, clean modern styling for tables, forms and buttons, readable colours,
     visible keyboard focus. Old page scripts keep working untouched.
   - **B. Shared building blocks.** Form fields linked to their labels, a loading bar on every page
     change and form send, confirmation before delete, sorting and search on big lists, plain error
     messages.
   - **C. Hotwire added next to the old scripts** (Turbo and Stimulus). Switched on only for
     screens already converted, because the old Prototype page scripts do not survive Turbo's page
     swapping.
   - **D. Screen by screen, most used first:** login and start page, users, devices, tariffs and
     rates, call history, payments, DIDs, providers and LCR, then the customer screens, then the rest.
     Each screen loses its old Prototype/jQuery code, gets Stimulus, and is checked with real data.
     **Add-ons guide (owner, 2026-12-07):** the start page's ADDONS box keeps showing every add-on
     with its ON/OFF status, and the skipped add-ons (Auto Dialer, Callback, Calling Cards, Call Shop,
     SMS, Resellers, Reseller PRO, Multi-Level Resellers; see `docs/SKIPPED.md`) stay in the menu for
     now. With the start page redesign, add a guide window (modal) that explains each add-on: what it
     does, whether it is in use in this product, and where to find it. Decide then whether the
     skipped ones are hidden from the menu.
   - **E. Remove the old libraries** (Prototype, script.aculo.us, jQuery 1.4/1.8, jqWidgets, Flash)
     once no screen uses them.
6. Pilot with a few customers, then move over. The old server keeps running until then.

## Known changes from the old system

| Old | New |
|---|---|
| Asterisk 1.8.x | Asterisk 22 LTS |
| `chan_sip` (`sip.conf`, `sip_didww.conf`, `sip_didx.conf`) | PJSIP |
| MeetMe | ConfBridge |
| `app_mor.so` (closed, compiled) | New engine in `engine/` |
| Rails 4.1.5, Ruby 2.x, `prototype-rails`, `protected_attributes` | Rails 7.2, Ruby 3.3, plain JS / jQuery, strong parameters |
| MySQL 5.6 | MySQL 8 |
| CentOS 6.10 | Ubuntu 24.04 LTS |
