#!/bin/bash
# Load test on the LIVE setup (compose.prod.yaml): how many calls at once this server handles.
# Run on the server in the project folder, at a quiet time (it uses all the processor):
#
#   sudo scripts/load-test-live.sh RATE TALK_MS SECONDS
#   sudo scripts/load-test-live.sh 10 10500 60    10 new calls per second, about 105 at once
#   sudo scripts/load-test-live.sh 26 10500 60    old peak: 26 per second, about 274 at once
# Over SSH, run it detached so a dropped connection cannot stop it halfway:
#   setsid nohup scripts/load-test-live.sh 26 10500 60 > /root/load-test.log 2>&1 &
#
# For the length of the test it adds 50 test customers with one phone each (ids 900101-900150, names
# load_001 ...), the test LCR/tariffs/pretend provider of scripts/test-live-call.sh (ids 900001/900002),
# and two short-lived SIPp containers on the internal network (nothing opened to the internet).
# Everything is removed again at the end, also the test calls from call history.
# The test phones send no sound; real calls also carry audio, which costs Asterisk extra processor.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
RATE="${1:?rate (calls per second)}"; TALK_MS="${2:?talk time in ms}"; SECS="${3:?test length in s}"
for v in "$RATE" "$TALK_MS" "$SECS"; do [[ "$v" =~ ^[0-9]+$ ]] || { echo "numbers only"; exit 1; }; done
CALLS=$((RATE * SECS))
DC=(docker compose -f compose.prod.yaml)
SIPP_IMAGE=${SIPP_IMAGE:-ringguru-sipp}
PROV=ringguru-load-provider
PHONE=ringguru-load-phone
# The firewall rejects more than 20 SIP INVITEs per second from one IP (old MOR rule, engine/firewall.go),
# and each test call sends 2 (first try, then with password). Like real traffic from many phones, the
# calls come from several test phones on their own internal addresses, at most 8 calls per second each.
NPH=$(( (RATE + 7) / 8 ))
[ "$NPH" -le 9 ] || { echo "at most 72 calls per second"; exit 1; }
PHONES=(); for i in $(seq "$NPH"); do PHONES+=("$PHONE-$i"); done
phone_ip() { echo "172.30.0.$((20 + $1))"; }
SECRET=$(openssl rand -hex 16)
OUT=$(mktemp -d)

ast=$("${DC[@]}" ps -q asterisk); my=$("${DC[@]}" ps -q mysql)
[ -n "$ast" ] && [ -n "$my" ] || { echo "STOP: the live setup is not running"; exit 1; }
# Internal network of the engine (Asterisk itself runs on the server's own network, reached at 172.30.0.1 from it)
net=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$("${DC[@]}" ps -q engine)" | tr ' ' '\n' | grep '_voip$')
AST_IP=172.30.0.1
sql() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$my" mysql -uroot -N "${DB_NAME:-mor}" "$@"; }

# Never delete real data: the test's own ids must be free (or hold only earlier test rows).
real=$(sql < db/fixtures/test_ids_in_use.sql)
real2=$(sql -e "SELECT (SELECT COUNT(*) FROM users WHERE id BETWEEN 900101 AND 900199 AND username NOT LIKE 'load\_%')
  + (SELECT COUNT(*) FROM devices WHERE id BETWEEN 900101 AND 900199 AND name NOT LIKE 'load\_%')")
if [ "$real" != 0 ] || [ "$real2" != 0 ]; then
  echo "STOP: real customers or phones use the test ids (900001/900002 or 900101-900199). Nothing was changed."
  exit 1
fi

hangup_test_calls() {  # calls of the test phones still open in Asterisk (e.g. the test was stopped midway)
  docker exec "$ast" asterisk -rx "core show channels concise" 2>/dev/null | cut -d'!' -f1 | grep -E '^PJSIP/(load_|test_phone)' \
    | while read -r c; do docker exec "$ast" asterisk -rx "channel request hangup $c" >/dev/null 2>&1; done || true
}
cleanup() {
  [ -n "${s1:-}" ] && kill "$s1" "$s2" "$s3" 2>/dev/null || true
  hangup_test_calls
  for _ in $(seq 15); do [ "$(sql -e "SELECT COUNT(*) FROM activecalls WHERE src_device_id BETWEEN 900101 AND 900150" 2>/dev/null)" = 0 ] && break; sleep 2; done
  docker rm -f "$PROV" "${PHONES[@]}" >/dev/null 2>&1 || true
  sql <<'EOF' || true
DELETE FROM calls WHERE src_device_id = 900001 OR src_device_id BETWEEN 900101 AND 900150;
DELETE FROM activecalls WHERE src_device_id = 900001 OR src_device_id BETWEEN 900101 AND 900150;
DELETE FROM devices WHERE id BETWEEN 900101 AND 900150 AND name LIKE 'load\_%';
DELETE FROM users   WHERE id BETWEEN 900101 AND 900150 AND username LIKE 'load\_%';
DELETE FROM ratedetails WHERE rate_id IN (900001, 900002);
DELETE FROM rates       WHERE id IN (900001, 900002);
DELETE FROM lcrproviders WHERE lcr_id = 900001;
DELETE FROM lcr_timeperiods WHERE main_lcr_id = 900001;
DELETE FROM lcrs        WHERE id = 900001;
DELETE FROM providers   WHERE id = 900001;
DELETE FROM devices     WHERE id IN (900001, 900002);
DELETE FROM users       WHERE id = 900001;
DELETE FROM tariffs     WHERE id IN (900001, 900002);
-- numbering back to "highest id + 1", so new real rows do not continue after the test ids
ALTER TABLE users AUTO_INCREMENT = 1;
ALTER TABLE devices AUTO_INCREMENT = 1;
ALTER TABLE providers AUTO_INCREMENT = 1;
ALTER TABLE tariffs AUTO_INCREMENT = 1;
ALTER TABLE rates AUTO_INCREMENT = 1;
ALTER TABLE lcrs AUTO_INCREMENT = 1;
ALTER TABLE calls AUTO_INCREMENT = 1;
ALTER TABLE activecalls AUTO_INCREMENT = 1;
EOF
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
sp=()

echo "== test data (50 customers, balance 1000 each)"
{ printf "SET @test_secret = '%s';\n" "$SECRET"; cat db/fixtures/test_call_setup.sql db/fixtures/load_test_setup.sql; } | sql
docker image inspect "$SIPP_IMAGE" >/dev/null 2>&1 || docker build -q -t "$SIPP_IMAGE" docker/sipp >/dev/null
docker rm -f "$PROV" "${PHONES[@]}" >/dev/null 2>&1 || true
docker run -d --name "$PROV" --network "$net" --ip 172.30.0.20 "$SIPP_IMAGE" \
  sipp -sn uas -i 172.30.0.20 -p 5060 >/dev/null
for i in $(seq "$NPH"); do
  docker run -d --name "$PHONE-$i" --network "$net" --ip "$(phone_ip "$i")" -v "$PWD/docker/sipp/scenarios:/scenarios:ro" \
    "$SIPP_IMAGE" sleep infinity >/dev/null
  # SIPp builds its SIP message ids (Via branch, tags) from its process number, and every fresh container
  # starts at the same number; Asterisk would mix up calls of different test phones. So each phone
  # starts SIPp at its own process number.
  docker exec "$PHONE-$i" sh -c "n=$((i * 400)); while [ \$n -gt 0 ]; do /bin/true; n=\$((n-1)); done"
done
echo -n "  waiting for Asterisk to load the 50 test phones"
for _ in $(seq 90); do
  docker exec "$ast" asterisk -rx "pjsip show endpoint load_050" 2>/dev/null | grep -c "Endpoint:  load_050" >/dev/null && break
  echo -n .; sleep 1
done; echo
docker exec "$ast" asterisk -rx "pjsip show endpoint load_050" 2>/dev/null | grep -c "Endpoint:  load_050" >/dev/null \
  || { echo "STOP: Asterisk did not load the test phones"; exit 1; }
docker exec "$ast" asterisk -rx "dialplan reload" >/dev/null
for p in "${PHONES[@]}"; do
  { echo "SEQUENTIAL"; for i in $(seq -w 1 50); do printf 'load_0%s;[authentication username=load_0%s password=%s]\n' "$i" "$i" "$SECRET"; done; } \
    | docker exec -i "$p" sh -c 'cat > /tmp/load_users.csv'
done

before=$(sql -e "SELECT IFNULL(MAX(id),0) FROM calls")
bal_before=$(sql -e "SELECT SUM(balance) FROM users WHERE id BETWEEN 900101 AND 900150")
start_iso=$(date -u +%Y-%m-%dT%H:%M:%SZ)
( while :; do sql -e "SELECT COUNT(*) FROM activecalls" 2>/dev/null; sleep 1; done ) > "$OUT/active.txt" &
s1=$!
( while :; do docker stats --no-stream --format '{{.Name}};{{.CPUPerc}};{{.MemUsage}}' "$ast" \
    "$("${DC[@]}" ps -q engine)" "$my" "${PHONES[@]}" "$PROV" 2>/dev/null; done ) > "$OUT/stats.txt" &
s2=$!
vmstat -n 1 > "$OUT/vmstat.txt" &
s3=$!

CALLS=$(( CALLS / NPH * NPH ))
echo "== $CALLS calls at $RATE per second from $NPH test phone address(es), talk $TALK_MS ms"
t0=$(date +%s)
for i in $(seq "$NPH"); do  # each phone: RATE calls per NPH seconds
  docker exec -w /tmp "$PHONE-$i" sipp "$AST_IP:5060" -sf /scenarios/load_call.xml -inf /tmp/load_users.csv \
    -key dst 37060000001 -d "$TALK_MS" -i "$(phone_ip "$i")" -p 5070 -r "$RATE" -rp "$((NPH * 1000))" -m "$((CALLS / NPH))" -l 5000 \
    -timeout $((SECS + TALK_MS / 1000 + 60))s -nostdin -trace_rtt -rtt_freq 1 -trace_err -error_file /tmp/load_err.log \
    -fd 1 > "$OUT/sipp-$i.txt" 2>&1 || echo "(SIPp $i exit code $?)" &
  sp+=($!)
done
wait "${sp[@]}"   # only the test phones, not the samplers above
echo "SIPp ran $(( $(date +%s) - t0 )) s"
# until the engine has written every call to call history (activecalls empty, count stable)
n=-1
for _ in $(seq 60); do
  sleep 2
  m=$(sql -e "SELECT COUNT(*) FROM calls WHERE id > $before AND src_device_id BETWEEN 900101 AND 900150")
  [ "$(sql -e "SELECT COUNT(*) FROM activecalls")" = 0 ] && [ "$m" = "$n" ] && break
  n=$m
done
kill "$s1" "$s2" "$s3" 2>/dev/null || true; s1=""
for p in "${PHONES[@]}"; do
  docker exec "$p" sh -c 'cat /tmp/load_call_*_rtt.csv 2>/dev/null' >> "$OUT/rtt.csv" || true
  docker exec "$p" sh -c 'cat /tmp/load_err.log 2>/dev/null' >> "$OUT/err.log" || true
done
cat "$OUT"/sipp-*.txt > /root/last-load-sipp.txt 2>/dev/null || true
"${DC[@]}" logs --no-log-prefix --since "$start_iso" engine > "$OUT/engine.log" 2>&1

pct() { sort -n | awk '{a[NR]=$1} END {if (NR==0) {print "none"; exit}
  m=int(NR*0.5)+1; p95=int(NR*0.95)+1; if (p95>NR) p95=NR; p99=int(NR*0.99)+1; if (p99>NR) p99=NR
  printf "median %.1f ms, p95 %.1f ms, p99 %.1f ms, max %.1f ms (%d)\n", a[m], a[p95], a[p99], a[NR], NR}'; }
ms() { awk '{v=$1; if (v ~ /µs$/) {sub(/µs$/,"",v); v/=1000} else if (v ~ /ms$/) {sub(/ms$/,"",v)} else if (v ~ /s$/) {sub(/s$/,"",v); v*=1000}; print v}'; }

echo
echo "== results"
sippsum() { for f in "$OUT"/sipp-*.txt; do awk -F'|' -v k="$1" '$0 ~ k {v=$3} END {print v+0}' "$f"; done | awk '{s+=$1} END {print s+0}'; }
echo "SIPp: successful $(sippsum 'Successful call'), failed $(sippsum 'Failed call')"
sql -t -e "SELECT disposition, hangupcause, COUNT(*) calls, ROUND(AVG(billsec),1) avg_billsec
  FROM calls WHERE id > $before AND src_device_id BETWEEN 900101 AND 900150 GROUP BY 1,2 ORDER BY 3 DESC"
echo "Why calls failed (SIPp, most common first):"
grep -aoE "(Aborting call|Call-ID|SIP/2.0 [0-9]{3} [A-Za-z ]+|[Tt]imeout[^.]*|[Uu]nexpected [a-z]+[^.]*)" "$OUT/err.log" \
  | grep -v Call-ID | sed -E 's/[0-9]{5,}/N/g' | sort | uniq -c | sort -rn | head -6 || echo "  none"   # (no failures: grep finds nothing)
echo "Most calls at once: $(sort -n "$OUT/active.txt" | tail -1)"
echo "Call setup seen by the phone: $(awk -F';' '$2+0>0 {print $2}' "$OUT/rtt.csv" | pct)"
echo "Engine routing step:          $(grep -E '^[0-9/: .]+ route .* -> ' "$OUT/engine.log" | sed -E 's/.* in ([0-9.]+[µm]?s) \(decide.*/\1/' | ms | pct)"
echo "Whole server processor busy (all $(nproc) cores): $(awk 'NR>2 && $15!="" {print 100-$15}' "$OUT/vmstat.txt" | pct | sed 's/ ms/ %/g')"
echo "Per part, peak (% of one core) and memory:"
awk -F';' '{gsub(/%/,"",$2); if ($2+0 > max[$1]) {max[$1]=$2+0; mem[$1]=$3}} END {for (n in max) printf "  %-28s %6.1f  %s\n", n, max[n], mem[n]}' "$OUT/stats.txt" \
  | sed -e "s/$ast/asterisk/; s/$my/mysql/" | sort
bal_after=$(sql -e "SELECT SUM(balance) FROM users WHERE id BETWEEN 900101 AND 900150")
charged=$(sql -e "SELECT ROUND(IFNULL(SUM(user_price),0), 6) FROM calls WHERE id > $before AND src_device_id BETWEEN 900101 AND 900150")
echo "Money: balances went down by $(awk "BEGIN {printf \"%.6f\", $bal_before - $bal_after}"), call prices add up to $charged"
echo "Left over in Asterisk: $(docker exec "$ast" asterisk -rx 'core show channels count' | grep -m1 'active channel' | awk '{print $1}') channels"
echo "== removing the test data"
cleanup; trap - EXIT
echo "  test rows left: $(sql -e "SELECT (SELECT COUNT(*) FROM users WHERE id = 900001 OR id BETWEEN 900101 AND 900150) + (SELECT COUNT(*) FROM calls WHERE src_device_id BETWEEN 900101 AND 900150)")"
