#!/usr/bin/env bash
# Local call test, no real provider needed:
#   test phone (SIPp) registers -> calls through Asterisk + engine -> pretend provider (SIPp) answers.
# Then shows the rows written to the calls table (the "Last calls" page reads the same rows).
#
#   scripts/test-call.sh                 answered call to 37060000001, 3 s talk
#   scripts/test-call.sh 4930123456 1000 another number / talk time in ms
#   scripts/test-call.sh 37060000001 10000 0.001   start the test user with balance 0.001 (time limit test)
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
DST="${1:-37060000001}"
TALK_MS="${2:-3000}"
BALANCE="${3:-1}"
[[ "$BALANCE" =~ ^-?[0-9]+(\.[0-9]+)?$ ]] || { echo "balance must be a number"; exit 1; }

mysql_root() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot "${DB_NAME:-mor}" "$@"; }

echo "== test data"
{ printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_call_setup.sql; echo "UPDATE users SET balance = $BALANCE WHERE id = 900001;"; } | mysql_root

echo "== services"
docker compose --profile test up -d --wait engine asterisk sipp-provider sipp-phone >/dev/null 2>&1
# wait until Asterisk has loaded the generated phone/provider config
for i in $(seq 1 30); do
  docker compose exec -T asterisk asterisk -rx "pjsip show endpoint test_phone" 2>/dev/null | grep -q "Endpoint:  test_phone" && break
  sleep 1
done
docker compose exec -T asterisk asterisk -rx "dialplan reload" >/dev/null

before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
echo "== calling $DST from test_phone (user balance $BALANCE)"
docker compose exec -T sipp-phone sipp 172.30.0.10:5060 -sf /scenarios/phone_call.xml \
  -s test_phone -au test_phone -ap "$MOR_TEST_DEVICE_SECRET" -key dst "$DST" -d "$TALK_MS" \
  -i 172.30.0.21 -p 5070 -m 1 -timeout 30s -timeout_error -nostdin -trace_err -error_file /tmp/sipp_err.log \
  >/dev/null 2>&1 && echo "SIPp: scenario finished" || { echo "SIPp: FAILED"; docker compose exec -T sipp-phone cat /tmp/sipp_err.log 2>/dev/null | tail -30; }
sleep 1

echo "== new calls rows"
mysql_root -t -e "SELECT id, calldate, src, dst, localized_dst, disposition, hangupcause, duration, billsec,
    src_device_id, user_id, provider_id, prefix, user_rate, user_billsec, user_price, provider_rate, provider_billsec,
    provider_price
  FROM calls WHERE id > $before ORDER BY id"
echo "== test user balance after the call (was $BALANCE)"
mysql_root -N -e "SELECT balance FROM users WHERE id = 900001"
echo "== active calls left (should be none)"
mysql_root -N -e "SELECT COUNT(*) FROM activecalls WHERE src_device_id = 900001"
echo "== engine log"
docker compose logs --no-log-prefix --since 60s engine | grep -E "route|cdr" | tail -4
