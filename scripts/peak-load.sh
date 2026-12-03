#!/bin/bash
# Old system's peak load, worked out from the imported `calls` table.
# Prints: peak concurrent calls, peak calls per second, busiest hours and days.
# Writes intermediate files to db/analysis/ (git-ignored data, no phone numbers).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p db/analysis
sql() { docker exec -i mor-next-mysql-1 sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot -N mor "$@"' -- "$@"; }

echo "== Calls: range and totals"
sql -e "SELECT MIN(calldate), MAX(calldate), COUNT(*), SUM(disposition='ANSWERED'),
               ROUND(SUM(billsec)/60) AS billed_minutes FROM calls;"

# Start (unix time) and total length (ringing + talk) of every call
sql -e "SELECT UNIX_TIMESTAMP(calldate), duration FROM calls WHERE calldate > '2000-01-01';" > db/analysis/call_times.tsv

python3 -I - db/analysis/call_times.tsv <<'PY'
import sys, collections, datetime
events = []
per_sec = collections.Counter()
per_hour = collections.Counter()
per_day = collections.Counter()
with open(sys.argv[1]) as f:
    for line in f:
        s, d = line.split('\t')
        s = int(s); d = max(int(d), 0)
        events.append((s, 1)); events.append((s + d, -1))
        per_sec[s] += 1
        t = datetime.datetime.utcfromtimestamp(s)
        per_hour[t.strftime('%Y-%m-%d %H:00')] += 1
        per_day[t.strftime('%Y-%m-%d')] += 1
events.sort(key=lambda e: (e[0], e[1]))  # ends before starts at the same second
cur = peak = 0; peak_at = None
for t, e in events:
    cur += e
    if cur > peak:
        peak, peak_at = cur, t
print("== Peak concurrent calls:", peak, "at", datetime.datetime.utcfromtimestamp(peak_at), "(server time)")
sec, n = per_sec.most_common(1)[0]
print("== Peak new calls in one second:", n, "at", datetime.datetime.utcfromtimestamp(sec))
top = sorted(per_sec.values(), reverse=True)
p = lambda q: top[int(len(top) * q)] if top else 0
print("   seconds with calls:", len(top), "| 99th pct busiest second:", p(0.01))
print("== Busiest hours (calls started)")
for h, n in per_hour.most_common(5):
    print("  ", h, n, "calls,", round(n / 3600, 2), "per second on average")
print("== Busiest days")
for d, n in per_day.most_common(5):
    print("  ", d, n)
print("== Days with data:", len(per_day), "| average calls per day:", round(sum(per_day.values()) / max(len(per_day), 1)))
PY

echo "== server_loadstats (old server's own load samples)"
sql -e "SELECT COUNT(*), MIN(datetime), MAX(datetime), MAX(cpu_general_load), MAX(cpu_loadstats1), MAX(hdd_util), MAX(cpu_mysql_load), MAX(cpu_ruby_load), MAX(cpu_asterisk_load) FROM server_loadstats;" 2>&1 || true
