#!/usr/bin/env bash
# Load test: many test phones call through Asterisk + engine to the pretend provider (SIPp) at a set rate.
#
#   scripts/load-test.sh RATE TALK_MS SECONDS [DST]
#   scripts/load-test.sh 26 10500 60    old peak: 26 new calls/s, about 274 at once, for 60 s
#   scripts/load-test.sh 50 11500 60    target: 50 new calls/s, about 575 at once
#   LOADTEST_ONE_USER=1 scripts/load-test.sh 50 11500 60    same, but all 50 phones belong to one customer
#
# Uses 50 test users (ids 900101+, balance 1000, db/fixtures/load_test_setup.sql) and a wider audio port
# range (docker/loadtest/). Reports: calls made and failed, most calls at once, call setup time seen by
# the phone, engine decision time, CPU and memory, money check (balances vs call prices), leftovers.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
RATE="${1:?rate (calls per second)}"; TALK_MS="${2:?talk time in ms}"; SECS="${3:?test length in s}"
DST="${4:-37060000001}"
for v in "$RATE" "$TALK_MS" "$SECS"; do [[ "$v" =~ ^[0-9]+$ ]] || { echo "numbers only"; exit 1; }; done
[[ "$DST" =~ ^[0-9]+$ ]] || { echo "number must be digits"; exit 1; }
CALLS=$((RATE * SECS))
OUT="${LOADTEST_OUT:-$(mktemp -d)}"; mkdir -p "$OUT"
DC=(docker compose -f compose.yaml -f docker/loadtest/compose.loadtest.yaml --profile test)
mysql_root() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot mor "$@"; }

echo "== test data (50 users, balance 1000)"
{ printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"
  cat db/fixtures/test_call_setup.sql db/fixtures/load_test_setup.sql
  [ "${LOADTEST_ONE_USER:-0}" = 1 ] && echo "UPDATE devices SET user_id = 900101 WHERE id BETWEEN 900101 AND 900150;"
  true; } | mysql_root
[ "${LOADTEST_ONE_USER:-0}" = 1 ] && echo "   (all phones belong to user 900101)"

echo "== services (wide audio port range)"
"${DC[@]}" up -d --wait engine asterisk sipp-provider sipp-phone >/dev/null 2>&1
for i in $(seq 1 40); do
  "${DC[@]}" exec -T asterisk asterisk -rx "pjsip show endpoint load_050" 2>/dev/null | grep -q "Endpoint:  load_050" && break
  sleep 1
done
"${DC[@]}" exec -T asterisk asterisk -rx "dialplan reload" >/dev/null
"${DC[@]}" exec -T asterisk asterisk -rx "rtp show settings" | grep -i "port"
# phone list for SIPp (stays inside the container; holds the local test password)
{ echo "SEQUENTIAL"; for i in $(seq -w 1 50); do printf 'load_0%s;[authentication username=load_0%s password=%s]\n' "$i" "$i" "$MOR_TEST_DEVICE_SECRET"; done; } \
  | "${DC[@]}" exec -T sipp-phone sh -c 'cat > /tmp/load_users.csv; rm -f /tmp/load_*rtt.csv /tmp/load_err.log'

before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
bal_before=$(mysql_root -N -e "SELECT SUM(balance) FROM users WHERE id BETWEEN 900101 AND 900150")
start_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)

# samplers: calls at once (activecalls, what MOR itself counts) and CPU/memory
( while :; do mysql_root -N -e "SELECT COUNT(*) FROM activecalls" 2>/dev/null; sleep 1; done ) > "$OUT/active.txt" &
s1=$!
( while :; do docker stats --no-stream --format '{{.Name}};{{.CPUPerc}};{{.MemUsage}}' \
    mor-next-asterisk-1 mor-next-engine-1 mor-next-mysql-1 mor-next-sipp-provider-1 mor-next-sipp-phone-1 2>/dev/null; done ) > "$OUT/stats.txt" &
s2=$!
trap 'kill $s1 $s2 2>/dev/null || true' EXIT

echo "== $CALLS calls at $RATE/s, talk $TALK_MS ms, to $DST (results in $OUT)"
t0=$(date +%s)
"${DC[@]}" exec -T -w /tmp sipp-phone sipp 172.30.0.10:5060 -sf /scenarios/load_call.xml -inf /tmp/load_users.csv \
  -key dst "$DST" -d "$TALK_MS" -i 172.30.0.21 -p 5070 -r "$RATE" -m "$CALLS" -l 5000 \
  -timeout $((SECS + TALK_MS / 1000 + 60))s -nostdin -trace_rtt -rtt_freq 1 -trace_err -error_file /tmp/load_err.log \
  -trace_stat -stf /tmp/load_stat.csv -fd 1 > "$OUT/sipp.txt" 2>&1 || echo "(SIPp exit code $?)"
echo "SIPp ran $(( $(date +%s) - t0 )) s"
sleep 3   # let the last hang-ups be written
{ kill $s1 $s2; wait $s1 $s2; } 2>/dev/null || true

"${DC[@]}" exec -T sipp-phone sh -c 'cat /tmp/load_call_*_rtt.csv 2>/dev/null' > "$OUT/rtt.csv" || true
"${DC[@]}" exec -T sipp-phone sh -c 'tail -n 2 /tmp/load_stat.csv 2>/dev/null' > "$OUT/stat.csv" || true
"${DC[@]}" exec -T sipp-phone sh -c 'grep -c "" /tmp/load_err.log 2>/dev/null; tail -n 20 /tmp/load_err.log 2>/dev/null' > "$OUT/sipp_err.txt" || true
"${DC[@]}" logs --no-log-prefix --since "$start_iso" engine > "$OUT/engine.log" 2>&1

pct() { sort -n | awk '{a[NR]=$1} END {if (NR==0) {print "none"; exit}
  printf "median %.1f ms, p95 %.1f ms, p99 %.1f ms, max %.1f ms (%d)\n", a[int(NR*0.5)+1], a[int(NR*0.95)+1>NR?NR:int(NR*0.95)+1], a[int(NR*0.99)+1>NR?NR:int(NR*0.99)+1], a[NR], NR}'; }
ms() { awk '{v=$1; if (v ~ /µs$/) {sub(/µs$/,"",v); v/=1000} else if (v ~ /ms$/) {sub(/ms$/,"",v)} else if (v ~ /s$/) {sub(/s$/,"",v); v*=1000}; print v}'; }

echo
echo "== results"
echo "SIPp: $(grep -E 'Successful call|Failed call' "$OUT/sipp.txt" | tr -s ' ' | tr '\n' ' ')"
echo "SIPp errors logged: $(head -1 "$OUT/sipp_err.txt" 2>/dev/null || echo 0)"
mysql_root -t -e "SELECT disposition, hangupcause, COUNT(*) calls, ROUND(AVG(billsec),1) avg_billsec
  FROM calls WHERE id > $before AND src_device_id BETWEEN 900101 AND 900150 GROUP BY 1,2 ORDER BY 3 DESC"
echo "Most calls at once (activecalls): $(sort -n "$OUT/active.txt" | tail -1)"
echo "Call setup seen by the phone (INVITE with password -> 200 OK, includes provider): $(awk -F';' 'NR>1 && $2+0>0 {print $2}' "$OUT/rtt.csv" | pct)"
echo "Engine routing step (whole AGI step): $(grep -E '^[0-9/: .]+ route .* -> ' "$OUT/engine.log" | sed -E 's/.* in ([0-9.]+[µm]?s) \(decide.*/\1/' | ms | pct)"
echo "Engine decision only:                 $(grep -E '^[0-9/: .]+ route .* -> ' "$OUT/engine.log" | sed -E 's/.*\(decide ([0-9.]+[µm]?s),.*/\1/' | ms | pct)"
echo "Engine refusals: $(grep -cE '^[0-9/: .]+ route .*: .*\([0-9]+\) in' "$OUT/engine.log" || true), errors: $(grep -ciE 'agi|error|balance check:' "$OUT/engine.log" | head -1)"
grep -iE ' agi |error|balance check' "$OUT/engine.log" | head -5 || true
echo "CPU peak (% of one core) and memory:"
awk -F';' '{gsub(/%/,"",$2); if ($2+0 > max[$1]) {max[$1]=$2+0; mem[$1]=$3}} END {for (n in max) printf "  %-28s %6.1f%%  %s\n", n, max[n], mem[n]}' "$OUT/stats.txt" | sort
bal_after=$(mysql_root -N -e "SELECT SUM(balance) FROM users WHERE id BETWEEN 900101 AND 900150")
charged=$(mysql_root -N -e "SELECT IFNULL(SUM(user_price),0) FROM calls WHERE id > $before AND src_device_id BETWEEN 900101 AND 900150")
echo "Money: balances went down by $(echo "$bal_before - $bal_after" | bc), call prices add up to $charged"
echo "Left behind: activecalls $(mysql_root -N -e "SELECT COUNT(*) FROM activecalls WHERE src_device_id BETWEEN 900101 AND 900150"), Asterisk channels $("${DC[@]}" exec -T asterisk asterisk -rx 'core show channels count' | grep -m1 'active channel' | awk '{print $1}')"
