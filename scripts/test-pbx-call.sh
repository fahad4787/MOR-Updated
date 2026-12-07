#!/usr/bin/env bash
# Local test of the phone system features (calls between phones, voicemail, feature codes).
# No real phones needed: SIPp plays test_phone (900001). Test data: db/fixtures/test_pbx_setup.sql.
#   test_did_dest  900003  answers (SIPp at 172.30.0.20)
#   test_vm_phone  900004  never online: busy / no answer / offline go to its voicemail box
#
#   scripts/test-pbx-call.sh             all cases below
#   scripts/test-pbx-call.sh ext         test_phone calls extension 900003: answered, one "Local calls" row
#                                        (calls_local), no row in calls (not billed)
#   scripts/test-pbx-call.sh voicemail   test_phone calls 900004 (offline): its voicemail box records a message
#   scripts/test-pbx-call.sh listen      *97: own voicemail box (asks for the PIN when the box has one)
#   scripts/test-pbx-call.sh codes       *72 / *52 / *90 with keyed-in number 3456789#, then *73 / *53 / *91:
#                                        call flow rows as the old helper wrote them, and the right prompt
# DID calls that use the phones' call flows (forward, voicemail, ring groups): scripts/test-did-call.sh
#   forward | voicemail | rgsteps.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
CASE="${1:-all}"
mysql_root() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot mor "$@"; }
phone() { # phone <scenario> <number> <ms after answer>
  docker compose exec -T sipp-phone sipp 172.30.0.10:5060 -sf "/scenarios/$1" -s test_phone -au test_phone \
    -ap "$MOR_TEST_DEVICE_SECRET" -key dst "$2" -d "$3" -i 172.30.0.21 -p 5070 -m 1 -timeout 60s -timeout_error \
    -nostdin >/dev/null 2>&1 && echo "SIPp: scenario finished" || echo "SIPp: ended early (Asterisk hung up first: normal for voicemail and codes)"
}
flows() { mysql_root -N -e "SELECT IFNULL(GROUP_CONCAT(CONCAT(cf_type, '=', action, IF(data IS NULL OR data = '', '', CONCAT(' ', data)))
  ORDER BY cf_type SEPARATOR ', '), '(no rows)') FROM callflows WHERE device_id = 900001"; }
alog() { docker compose logs --no-log-prefix --since "$1" asterisk | sed 's/\x1b\[[0-9;]*m//g'; }

echo "== test data"
{ printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"
  cat db/fixtures/test_call_setup.sql db/fixtures/test_did_setup.sql db/fixtures/test_pbx_setup.sql; } | mysql_root
docker compose --profile test up -d --wait engine asterisk sipp-provider sipp-phone >/dev/null 2>&1
# each phone's dial plan steps, written by the web app as the old one did
for d in 900001 900003 900004; do
  [ "$(curl -s "http://localhost:3000/callc/device_extlines/$d")" = OK ] || { echo "web app did not write the steps of device $d"; exit 1; }
done
sleep 11 # the engine rewrites the dial plan from extlines every 10 s

run_ext() {
  echo "== ext: test_phone calls 900003"
  local calls local
  calls=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
  local=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls_local")
  phone phone_call.xml 900003 5000
  sleep 1
  mysql_root -t -e "SELECT src_device_id src_dev, src_user_id src_user, dst_device_id dst_dev, dst_user_id dst_user,
      (src_channel <> '') has_channel FROM calls_local WHERE id > $local"
  echo "new calls rows (should be 0): $(mysql_root -N -e "SELECT COUNT(*) FROM calls WHERE id > $calls")"
}
run_voicemail() {
  echo "== voicemail: test_phone calls 900004 (offline) and talks 20 s"
  local before after
  before=$(docker compose exec -T asterisk sh -c 'ls /var/spool/asterisk/voicemail/default/900004/INBOX/*.txt 2>/dev/null | wc -l')
  phone phone_call.xml 900004 20000
  after=$(docker compose exec -T asterisk sh -c 'ls /var/spool/asterisk/voicemail/default/900004/INBOX/*.txt 2>/dev/null | wc -l')
  echo "messages in box 900004: $before -> $after"
}
run_listen() {
  echo "== listen: *97"
  phone phone_call.xml '*97' 4000
  alog 15s | grep -oE "Executing \[\*97@mor_local:[0-9]\] [A-Za-z]+|Playing '[^']*'" | head -4
}
run_codes() {
  echo "== feature codes (forward number keyed in: 3456789#)"
  for c in '*72' '*52' '*90' '*73' '*53' '*91'; do
    case "$c" in '*72'|'*52'|'*90') phone phone_keys.xml "$c" 3500 >/dev/null ;; *) phone phone_call.xml "$c" 5000 >/dev/null ;; esac
    printf '%-4s %-40s %s\n' "$c" "$(alog 20s | grep -oE "Playing .(goodbye|call-fwd-unconditional|activated|de-activated|vm-enter-num-to-call)[^ ]*" | tail -1 | cut -c1-40)" "$(flows)"
  done
}

case "$CASE" in
  ext) run_ext ;; voicemail) run_voicemail ;; listen) run_listen ;; codes) run_codes ;;
  all) run_ext; run_voicemail; run_listen; run_codes ;;
  *) echo "unknown case $CASE"; exit 1 ;;
esac
echo "== Asterisk warnings in the last 2 minutes (expected: test_vm_phone cannot be reached, it is offline;
==   \"No audio available\": SIPp sends no sound while leaving the message)"
alog 2m | grep -E "WARNING|ERROR" | grep -v "Couldn't read username" | tail -5 || true
