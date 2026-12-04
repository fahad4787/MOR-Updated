#!/usr/bin/env bash
# Local tests of what happens when a provider fails, or the caller gives up. No real provider needed:
# the SIPp container plays three providers (answers on 5060, "out of service" 503 on 5064, rings
# forever on 5066). test_phone (SIPp) calls 37060000001 through TEST LCR.
#
#   scripts/test-failover.sh failover     LCR: down (1st), working (2nd)   -> answered by the 2nd provider
#   scripts/test-failover.sh nofailover   same, LCR "no fail-over" on      -> failed on the 1st, hangup cause 34
#   scripts/test-failover.sh noanswer     LCR: rings (1st, 5 s, "no answer = failed"), working (2nd) -> answered by the 2nd
#   scripts/test-failover.sh cancel       LCR: rings only; caller hangs up after 3 s ringing -> NO ANSWER, cause 241
#   scripts/test-failover.sh unknown      a provider calls a number that is not ours -> refused, cause 200;
#                                         an unknown phone (no account) calls -> Asterisk rejects it (no calls row)
#   scripts/test-failover.sh timeperiod   TEST LCR has a time period "now" that switches to an LCR with only
#                                         the "down" provider -> FAILED, provider 900002; then the same period
#                                         moved to another weekday -> normal route, answered by 900001
#   scripts/test-failover.sh all          all of the above, one after another
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
DST=37060000001

mysql_root() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot mor "$@"; }
prov_sipp() { docker compose exec -T sipp-provider "$@"; }

start_uas() {  # $1 scenario, $2 port: one background SIPp provider for one call (stops a leftover one first)
  prov_sipp sh -c 'for p in $(pgrep -x sipp); do tr "\0" " " < /proc/$p/cmdline | grep -q -- "-p $1 " && kill $p; done; true' sh "$2"
  prov_sipp sipp -sf "/scenarios/$1" -i 172.30.0.20 -p "$2" -m 1 -timeout 90s -bg >/dev/null 2>&1 || true
}

phone_call() {  # $1 scenario, $2 ms (talk time, or ring time before cancel)
  docker compose exec -T sipp-phone sipp 172.30.0.10:5060 -sf "/scenarios/$1" \
    -s test_phone -au test_phone -ap "$MOR_TEST_DEVICE_SECRET" -key dst "$DST" -d "$2" \
    -i 172.30.0.21 -p 5070 -m 1 -timeout 60s -timeout_error -nostdin >/dev/null 2>&1 \
    && echo "SIPp phone: scenario finished" || echo "SIPp phone: scenario NOT completed"
}

show() {  # $1 = calls.id before the test
  sleep 1
  mysql_root -t -e "SELECT id, disposition, hangupcause hgc, billsec, src_device_id src_dev, user_id, provider_id prov,
      user_price, provider_price, did_id, did_billsec FROM calls WHERE id > $1 ORDER BY id"
  echo "active calls left (should be 0): $(mysql_root -N -e "SELECT COUNT(*) FROM activecalls WHERE src_device_id IN (900001, 900002)")"
  docker compose logs --no-log-prefix --since 60s engine | grep -E " (route|cdr) " | tail -2 | sed -E 's/[0-9]{9,}/[number]/g'
}

run_case() {
  local c="$1"
  echo
  echo "=================== $c"
  { printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_call_setup.sql db/fixtures/test_failover_setup.sql; } | mysql_root
  case "$c" in
    failover|nofailover)
      mysql_root -e "UPDATE lcrproviders SET priority = 2 WHERE lcr_id = 900001 AND provider_id = 900001;
                     INSERT INTO lcrproviders (lcr_id, provider_id, active, priority) VALUES (900001, 900002, 1, 1);"
      [ "$c" = nofailover ] && mysql_root -e "UPDATE lcrs SET no_failover = 1 WHERE id = 900001"
      ;;
    noanswer)
      mysql_root -e "UPDATE providers SET timeout = 5, interpret_noanswer_as_failed = 1 WHERE id = 900003;
                     UPDATE lcrproviders SET priority = 2 WHERE lcr_id = 900001 AND provider_id = 900001;
                     INSERT INTO lcrproviders (lcr_id, provider_id, active, priority) VALUES (900001, 900003, 1, 1);"
      ;;
    cancel)
      mysql_root -e "DELETE FROM lcrproviders WHERE lcr_id = 900001;
                     INSERT INTO lcrproviders (lcr_id, provider_id, active, priority) VALUES (900001, 900003, 1, 1);"
      ;;
    unknown) ;;
    timeperiod)
      # LCR 900002 "TEST LCR period": only the provider that is down. Period on TEST LCR: today, all day.
      mysql_root -e "DELETE FROM lcr_timeperiods WHERE main_lcr_id BETWEEN 900001 AND 900099;
        INSERT INTO lcrs (id, name, \`order\`, user_id) VALUES (900002, 'TEST LCR period', 'priority', 0);
        INSERT INTO lcrproviders (lcr_id, provider_id, active, priority) VALUES (900002, 900002, 1, 1);
        INSERT INTO lcr_timeperiods (name, start_hour, end_hour, start_minute, end_minute, start_weekday, end_weekday,
                                     main_lcr_id, lcr_id, active)
        VALUES ('TEST today', 0, 23, 0, 59, DAYOFWEEK(NOW()), DAYOFWEEK(NOW()), 900001, 900002, 1);"
      ;;
    *) echo "unknown case $c"; exit 1 ;;
  esac
  wait_config
  local before; before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
  case "$c" in
    failover|nofailover)
      echo "expect: $( [ "$c" = failover ] && echo 'ANSWERED by provider 900001 after 900002 failed' || echo 'FAILED on provider 900002, cause 34')"
      start_uas uas_503.xml 5064
      phone_call phone_call.xml 3000
      ;;
    noanswer)
      echo "expect: provider 900003 rings 5 s, then ANSWERED by provider 900001"
      start_uas uas_ring.xml 5066
      phone_call phone_call.xml 3000
      ;;
    cancel)
      echo "expect: NO ANSWER, cause 241, provider 900003, no charge"
      start_uas uas_ring.xml 5066
      phone_call phone_cancel.xml 3000
      ;;
    timeperiod)
      sleep 4   # the engine re-reads the LCR time periods every 3 s
      echo "expect: time period active now -> LCR 900002 -> FAILED, cause 34, provider 900002"
      start_uas uas_503.xml 5064
      phone_call phone_call.xml 2000
      show "$before"
      before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
      mysql_root -e "UPDATE lcr_timeperiods SET start_weekday = MOD(DAYOFWEEK(NOW()), 7) + 1, end_weekday = MOD(DAYOFWEEK(NOW()), 7) + 1
                     WHERE main_lcr_id = 900001"
      sleep 4
      echo "expect: period moved to tomorrow -> main LCR -> ANSWERED by provider 900001"
      phone_call phone_call.xml 2000
      mysql_root -e "DELETE FROM lcr_timeperiods WHERE main_lcr_id BETWEEN 900001 AND 900099"
      ;;
    unknown)
      echo "expect: provider call to $DST -> FAILED, cause 200, no user"
      prov_sipp sipp 172.30.0.10:5060 -sn uac -s "$DST" -d 1000 -i 172.30.0.20 -p 5062 -m 1 \
        -timeout 20s -timeout_error -nostdin >/dev/null 2>&1 && echo "SIPp: answered (WRONG)" || echo "SIPp: refused (expected)"
      show "$before"
      before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
      echo "expect: phone without an account -> rejected by Asterisk (401/403), no calls row"
      docker compose exec -T sipp-phone sipp 172.30.0.10:5060 -sn uac -s "$DST" -d 1000 -i 172.30.0.21 -p 5072 -m 1 \
        -timeout 20s -timeout_error -nostdin >/dev/null 2>&1 && echo "SIPp: answered (WRONG)" || echo "SIPp: rejected (expected)"
      ;;
  esac
  show "$before"
}

wait_config() {  # the engine writes the PJSIP config from devices every 10 s
  for i in $(seq 1 30); do
    docker compose exec -T asterisk asterisk -rx "pjsip show endpoint prov_ring" 2>/dev/null | grep -q "Endpoint:  prov_ring" && return
    sleep 1
  done
  echo "WARNING: Asterisk has not loaded prov_ring yet"
}

docker compose --profile test up -d --wait engine asterisk sipp-provider sipp-phone >/dev/null 2>&1
docker compose exec -T asterisk asterisk -rx "dialplan reload" >/dev/null
CASE="${1:-all}"
if [ "$CASE" = all ]; then
  for c in failover nofailover noanswer cancel unknown timeperiod; do run_case "$c"; done
else
  run_case "$CASE"
fi
