# Progress

## Status key

| Status | Meaning |
|---|---|
| ✅ Done | Finished and checked |
| 🟡 Needs your check | Finished, but needs something only you can do (a real call, the live server) |
| 🔵 In progress | Being worked on |
| ⏳ Pending | Not started |
| ⛔ Blocked | Waiting on something (reason in notes) |

## Prototype

| # | Step | Status | Notes |
|---|---|---|---|
| 0 | Project setup (folder, CLAUDE.md, plan, safety settings) | ✅ Done | |
| 1 | Docker setup + MySQL 8 + import `mordb.sql` | ✅ Done | MySQL 8.4 on port 3307. Import takes 2 min 47 s; all 177 tables, 418 indexes and 3 triggers match |
| 2 | Feature list from the database (`docs/FEATURES.md`) | ✅ Done | Also old peak load in `docs/PERFORMANCE.md`: 274 calls at once, 26 new calls per second |
| 3 | Rails app copied to `web/` and upgraded to Rails 7.2 | ⏳ Pending | |
| 4 | Asterisk 22 + PJSIP, softphone call works | ⏳ Pending | Needs `asterisk -V` and `/usr` from the old server |
| 5 | Simple call engine (balance, rate, limit, charge) | ⏳ Pending | |

## Waiting on the owner

- Which add-ons are still wanted? Calling cards, call shop, callback, resellers, SMS and recordings are
  switched on but have no data (see `docs/FEATURES.md`).
- Optional: turn off automatic updates in Docker Desktop (Settings → Software updates). An update
  restarted Docker in the middle of the first import.
- Before day 3: `asterisk -V` and a copy of `/usr/lib/asterisk`, `/usr/lib64/asterisk`, `/usr/src`,
  `/usr/local` from the old server.

## Log

- 2026-12-03: Project created.
- 2026-12-03: Added 8 skills (copied from the Whatsapp Clone project): systematic-debugging,
  verification-before-completion, incremental-implementation, planning-and-task-breakdown, tdd,
  source-driven-development, security-and-hardening, karpathy-guidelines. Disk now 55 GB free.
- 2026-12-03: Day 1. MySQL 8.4 container running; old database imported (first try was cut off when
  Docker Desktop updated itself; wiped and imported again, 2 min 47 s). Checked: 177 tables, 418
  indexes, 3 triggers, no import errors. Wrote `docs/FEATURES.md` (what the server really uses:
  wholesale termination, LCR, DIDs, subscriptions, PBX, invoices) and `docs/PERFORMANCE.md` (old
  peak: 274 concurrent calls, 26 calls per second; targets 550 and 50). Disk 51 GB free.
