#!/bin/bash
# Test calls on the LIVE setup (compose.prod.yaml), before a real provider or phone is connected.
# Run on the server in the project folder, after scripts/server-install.sh:
#
#   sudo scripts/test-live-call.sh
#
# For a few seconds it adds a test customer, a test phone and a pretend provider (ids 900001/900002,
# names starting with "TEST"), makes three calls through Asterisk and the engine, and then removes
# everything it added again (also the test calls from call history). Real data is never touched.
#   1. answered call to 37060000001 (5 s talk): customer charged 0.02 per minute, provider cost 0.01
#   2. call to 4930123456: the customer has no price for it, must fail (code 203) and cost nothing
#   3. call with balance 0: must be refused (code 211, low balance)
# The pretend provider and test phone run as two short-lived containers (SIPp, the SIP test tool)
# on the setup's internal network; nothing is opened to the internet.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
DC=(docker compose -f compose.prod.yaml)
SIPP_IMAGE=${SIPP_IMAGE:-ringguru-sipp}
PROV=ringguru-test-provider
PHONE=ringguru-test-phone
SECRET=$(openssl rand -hex 16)
fail=0

ast=$("${DC[@]}" ps -q asterisk); my=$("${DC[@]}" ps -q mysql)
[ -n "$ast" ] && [ -n "$my" ] || { echo "STOP: the live setup is not running (scripts/server-install.sh)"; exit 1; }
# Internal network of the engine (Asterisk itself runs on the server's own network, reached at 172.30.0.1 from it)
net=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$("${DC[@]}" ps -q engine)" | tr ' ' '\n' | grep '_voip$')
AST_IP=172.30.0.1
sql() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$my" mysql -uroot -N "${DB_NAME:-mor}" "$@"; }
check() { if [ "$2" = "$3" ]; then echo "  OK    $1: $2"; else echo "  WRONG $1: $2 (expected $3)"; fail=1; fi; }

cleanup() {
  docker rm -f "$PROV" "$PHONE" >/dev/null 2>&1 || true
  sql <<'EOF' || true
DELETE FROM calls WHERE src_device_id = 900001 OR user_id = 900001;
DELETE FROM activecalls WHERE src_device_id = 900001;
DELETE FROM ratedetails WHERE rate_id IN (900001, 900002);
DELETE FROM rates       WHERE id IN (900001, 900002);
DELETE FROM lcrproviders WHERE lcr_id = 900001;
DELETE FROM lcr_timeperiods WHERE main_lcr_id = 900001;
DELETE FROM lcrs        WHERE id = 900001;
DELETE FROM providers   WHERE id = 900001;
DELETE FROM devices     WHERE id IN (900001, 900002);
DELETE FROM users       WHERE id = 900001;
DELETE FROM tariffs     WHERE id IN (900001, 900002);
-- The test rows use ids 900001 and up; without this, the next real customer, phone or tariff would
-- be numbered after them (900003 ...), far from 1. Back to "highest id + 1".
ALTER TABLE users AUTO_INCREMENT = 1;
ALTER TABLE devices AUTO_INCREMENT = 1;
ALTER TABLE providers AUTO_INCREMENT = 1;
ALTER TABLE tariffs AUTO_INCREMENT = 1;
ALTER TABLE rates AUTO_INCREMENT = 1;
ALTER TABLE lcrs AUTO_INCREMENT = 1;
EOF
}

# Never delete real data: stop if a real row sits on one of the exact ids the test uses.
real=$(sql < db/fixtures/test_ids_in_use.sql)
if [ "$real" != "0" ]; then
  echo "STOP: $real real customers, phones, tariffs or providers use the test ids 900001/900002, which this"
  echo "      test deletes when it cleans up. Nothing was changed."
  exit 1
fi
trap cleanup EXIT

echo "== Test tool (SIPp)"
docker image inspect "$SIPP_IMAGE" >/dev/null 2>&1 || docker build -q -t "$SIPP_IMAGE" docker/sipp >/dev/null
echo "  ready ($SIPP_IMAGE)"

# (no "| grep -q": grep stops reading early, Asterisk then fails on the closed pipe and pipefail counts that as "not loaded")
loaded() { docker exec "$ast" asterisk -rx "pjsip show endpoint test_phone" 2>/dev/null | grep -c "Endpoint:  test_phone" >/dev/null; }
gone() {  # the engine refreshes Asterisk's phone list every 10 s: wait until an old test phone is gone
  for _ in $(seq 30); do loaded || return 0; sleep 1; done; return 1
}

echo "== Test customer, phone and pretend provider (removed again at the end)"
cleanup
gone || { echo "STOP: an old test phone is still loaded in Asterisk after 30 s"; exit 1; }
{ printf "SET @test_secret = '%s';\n" "$SECRET"; cat db/fixtures/test_call_setup.sql; } | sql
# Test phone: one container for all calls. SIPp builds its SIP message ids from its process number;
# a fresh container always starts at the same number, and Asterisk would take a new call for a
# repeat of the last one. So: start at a random process number, one new process per call.
docker run -d --name "$PHONE" --network "$net" --ip 172.30.0.21 -v "$PWD/docker/sipp/scenarios:/scenarios:ro" \
  "$SIPP_IMAGE" sleep infinity >/dev/null
docker exec "$PHONE" sh -c 'n=$(( $(od -An -N2 -tu2 /dev/urandom) % 3000 )); while [ $n -gt 0 ]; do /bin/true; n=$((n-1)); done'
docker run -d --name "$PROV" --network "$net" --ip 172.30.0.20 "$SIPP_IMAGE" \
  sipp -sn uas -i 172.30.0.20 -p 5060 -trace_err >/dev/null
echo -n "  waiting for Asterisk to load the test phone"
for _ in $(seq 60); do loaded && break; echo -n .; sleep 1; done; echo
loaded || { echo "STOP: Asterisk did not load the test phone (engine log: ${DC[*]} logs engine)"; exit 1; }
docker exec "$ast" asterisk -rx "dialplan reload" >/dev/null

call() {  # number talk_ms -> runs one call from the test phone
  docker exec "$PHONE" sipp "$AST_IP:5060" -sf /scenarios/phone_call.xml -s test_phone -au test_phone -ap "$SECRET" \
    -key dst "$1" -d "$2" -i 172.30.0.21 -p 5070 -m 1 -timeout 30s -timeout_error -nostdin >/dev/null 2>&1 || true
  for _ in $(seq 15); do  # until the engine has written the call to call history
    sleep 1
    [ "$(sql -e "SELECT COUNT(*) FROM activecalls WHERE src_device_id = 900001")" = 0 ] \
      && [ "$(sql -e "SELECT COUNT(*) FROM calls WHERE src_device_id = 900001")" -gt "$n" ] && break
  done
  n=$(sql -e "SELECT COUNT(*) FROM calls WHERE src_device_id = 900001")
}
n=0
last() { sql -e "SELECT $1 FROM calls WHERE src_device_id = 900001 ORDER BY id DESC LIMIT 1"; }

echo "== 1. Answered call to 37060000001, 5 seconds talk"
call 37060000001 5000
check "result" "$(last disposition)" ANSWERED
s=$(last billsec)   # 5 s talk, plus up to 2 s for the call to be set up and ended
check "talk time 5-7 s" "$([ "$s" -ge 5 ] && [ "$s" -le 7 ] && echo yes || echo "$s s")" yes
check "customer price ($s s at 0.02/min)" "$(last 'ROUND(user_price, 6)')" "$(sql -e "SELECT ROUND(0.02 * $s / 60, 6)")"
check "provider cost ($s s at 0.01/min)" "$(last 'ROUND(provider_price, 6)')" "$(sql -e "SELECT ROUND(0.01 * $s / 60, 6)")"
check "customer balance" "$(sql -e 'SELECT ROUND(balance, 6) FROM users WHERE id = 900001')" "$(sql -e "SELECT ROUND(1 - 0.02 * $s / 60, 6)")"
check "calls still open" "$(sql -e 'SELECT COUNT(*) FROM activecalls WHERE src_device_id = 900001')" 0

echo "== 2. Call to 4930123456 (no price for this number)"
call 4930123456 1000
check "result" "$(last disposition)" FAILED
check "reason code" "$(last hangupcause)" 203
check "customer price" "$(last 'ROUND(IFNULL(user_price, 0), 6)')" 0.000000

echo "== 3. Call with balance 0"
sql -e "UPDATE users SET balance = 0 WHERE id = 900001"
call 37060000001 1000
check "result" "$(last disposition)" FAILED
check "reason code" "$(last hangupcause)" 211
check "balance stays" "$(sql -e 'SELECT ROUND(balance, 6) FROM users WHERE id = 900001')" 0.000000

echo "== Removing the test data"
cleanup; trap - EXIT
gone || echo "  note: the test phone is still loaded in Asterisk; the engine removes it within a minute"
check "test rows left" "$(sql -e 'SELECT (SELECT COUNT(*) FROM users WHERE id = 900001) + (SELECT COUNT(*) FROM calls WHERE src_device_id = 900001)')" 0
[ $fail = 0 ] && echo "All test calls worked." || { echo "Some checks were WRONG (above)."; exit 1; }
