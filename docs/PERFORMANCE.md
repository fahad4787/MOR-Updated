# Performance targets and measurements

The new system must be at least as fast as the old one. This file holds the targets (from the old
data) and every measurement we take while building.

## Old system's peak load

Worked out by `scripts/peak-load.sh` from the 2,137,787 calls between 2024-07-01 and 2024-10-20
(server time). "Concurrent" counts ringing and talking time together (`duration`).

| Measure | Old peak | When |
|---|---|---|
| Calls at the same time | **274** | 2024-09-10 18:50 |
| New calls in one second | **26** | 2024-10-15 14:52 |
| Busy second (99th percentile) | 10 new calls | |
| Busiest hour | 24,488 calls (6.8 per second on average) | 2024-09-10 18:00 |
| Busiest day | 131,976 calls | 2024-09-10 |
| Average day | 19,434 calls | |
| Old setting "maximum active calls" | 500 | `conflines` |

### Targets for the new system

| Target | Value | Why |
|---|---|---|
| Concurrent calls | at least **550** (2 × old peak) | headroom over 274, and above the old 500 limit |
| New calls per second | at least **50** (2 × old peak) | headroom over 26 |
| Added call setup time (authorise: balance + rate + route) | under **100 ms** at 50 calls per second | CLAUDE.md rule |
| Common web pages with real data | under **1 s** | CLAUDE.md rule |

These are checked with SIPp load tests in Part 2 of the plan.

### Old server's own load samples (`server_loadstats`, 2024-09-20 to 2024-10-20)

| | Average | Highest |
|---|---|---|
| Whole CPU (%) | 0.68 | 10.7 |
| Asterisk CPU (%) | 4.49 | 161.6 |
| MySQL CPU (%) | 1.30 | 39.1 |
| Disk busy (%) | 3.16 | 70.99 |

The old server was mostly idle. Its peaks came from Asterisk (calls), not from the database.

## Database notes

- MySQL 8 has no query cache (the old 5.6 server used one). Caching moves to memcached (`dalli`),
  as the old app already did for some pages.
- `conflines` has 5 copies of the same index on `name` (`name` … `name_5`). Kept for now (rule:
  never drop an old index without checking). Removing the 4 copies can be considered later.
- Slow query log is on locally, at 1 s (`docker/mysql/conf.d/mor.cnf`).

## Measurements log

| Date | What | Result |
|---|---|---|
| 2026-12-03 | Import of `mordb.sql` (1.2 GB) into MySQL 8.4 in Docker | 2 min 47 s, 177 tables, 418 indexes, 3 triggers (all match the dump) |
| 2026-12-03 | Peak-load analysis of 2.1 M calls | 29 s |
