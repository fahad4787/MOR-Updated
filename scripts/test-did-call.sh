#!/usr/bin/env bash
# Local test of an incoming call to one of our numbers (DID), no real provider needed:
#   pretend provider (SIPp) calls DID 999000900001 -> Asterisk + engine -> rings the DID owner's
#   device (the same SIPp container, which answers). Then shows the calls row and the owner's balance.
#
#   scripts/test-did-call.sh                 answered, 10 s talk: owner pays 0.03/min in 6 s steps
#   scripts/test-did-call.sh free            DID not active          -> refused, hangup cause 226
#   scripts/test-did-call.sh reserved        DID has no destination  -> 229
#   scripts/test-did-call.sh blocked         DID owner blocked       -> 237
#   scripts/test-did-call.sh lowbalance      DID owner balance 0     -> 213
#   scripts/test-did-call.sh limit           DID call limit reached  -> 219 (a fake call in progress)
#   scripts/test-did-call.sh customer        a customer (test_phone) dials the DID: connected inside the switch
#   scripts/test-did-call.sh ringgroup      the DID rings a "linear" ring group (40 s): test_phone first (offline,
#                                            fails at once), then test_did_dest (its own ring time 30 s) answers
#   scripts/test-did-call.sh ringall         same group as "ringall": both phones ring at once for 40 s
#   scripts/test-did-call.sh ownerspent      the owner's other running calls already used the balance -> 213
#   scripts/test-did-call.sh rgsteps         a ring group with its own dial plan steps, as the web app writes them
#                                            (all real ones): rings each phone through that phone's steps
#   scripts/test-did-call.sh forward         the DID's phone forwards every call to 37060000001 (call flow "before
#                                            call"): a second, normal outgoing call billed to that phone
#   scripts/test-did-call.sh voicemail 25000 the DID's phone (test_vm_phone) is offline: its call flow sends the
#                                            call to its voicemail box, which records the caller's message
#   scripts/test-did-call.sh ownercut 30000  the owner's money runs out during the call: the every-second
#                                            balance check hangs the DID call up after about 10 s
set -euo pipefail
cd "$(dirname "$0")/.."
set -a; . ./.env; set +a
CASE="${1:-answer}"
TALK_MS="${2:-10000}"
DID=999000900001

mysql_root() { docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mor-next-mysql-1 mysql -uroot mor "$@"; }

echo "== test data ($CASE)"
{ printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_call_setup.sql db/fixtures/test_did_setup.sql; } | mysql_root
mysql_root -e "DELETE FROM activecalls WHERE did_id = 900001 OR uniqueid = 'test-owner'"
case "$CASE" in
  answer|customer) ;;
  rgsteps)   { printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_pbx_setup.sql; } | mysql_root
              for d in 900001 900003 900004; do curl -sf "http://localhost:3000/callc/device_extlines/$d" >/dev/null; done
              mysql_root -e "DELETE FROM extlines WHERE exten = '900090';
                INSERT INTO ringgroups (id, name, timeout, strategy, did_id, user_id, created_at, updated_at)
                VALUES (900001, 'TEST ring group', 40, 'ringall', 0, 900002, NOW(), NOW());
                INSERT INTO ringgroups_devices (ringgroup_id, device_id, priority, created_at, updated_at)
                VALUES (900001, 900001, 1, NOW(), NOW()), (900001, 900003, 2, NOW(), NOW());
                INSERT INTO dialplans (id, name, dptype, data1, data2, user_id) VALUES (900001, 'TEST ring group', 'ringgroup', '900001', '900090', 900002);
                INSERT INTO extlines (context, exten, priority, app, appdata, device_id)
                VALUES ('mor_local', '900090', 1, 'Dial', 'Local/900001@mor_local/n&Local/900003@mor_local/n|40|', 0);
                UPDATE dids SET device_id = 0, dialplan_id = 900001 WHERE id = 900001"
              sleep 11 ;;
  forward)   { printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_pbx_setup.sql; } | mysql_root
              mysql_root -e "UPDATE callflows SET action = 'forward', data = '37060000001', data2 = 'external', data4 = '1'
                WHERE device_id = 900003 AND cf_type = 'before_call'"
              for d in 900001 900003 900004; do curl -sf "http://localhost:3000/callc/device_extlines/$d" >/dev/null; done
              sleep 11 ;;
  voicemail)  # phones' own steps (extlines) and test_vm_phone, as in scripts/test-pbx-call.sh
              { printf "SET @test_secret = '%s';\n" "$MOR_TEST_DEVICE_SECRET"; cat db/fixtures/test_pbx_setup.sql; } | mysql_root
              for d in 900001 900003 900004; do curl -sf "http://localhost:3000/callc/device_extlines/$d" >/dev/null; done
              mysql_root -e "UPDATE dids SET device_id = 900004 WHERE id = 900001"
              sleep 11 ;; # the engine rewrites the dial plan from extlines every 10 s
  free)       mysql_root -e "UPDATE dids SET status = 'free' WHERE id = 900001" ;;
  reserved)   mysql_root -e "UPDATE dids SET device_id = 0 WHERE id = 900001" ;;
  blocked)    mysql_root -e "UPDATE users SET blocked = 1 WHERE id = 900002" ;;
  lowbalance) mysql_root -e "UPDATE users SET balance = 0 WHERE id = 900002" ;;
  limit)      mysql_root -e "UPDATE dids SET call_limit = 1 WHERE id = 900001;
                INSERT INTO activecalls (server_id, uniqueid, start_time, did_id) VALUES (1, 'test-limit', UTC_TIMESTAMP(), 900001)" ;;
  ringgroup|ringall)
              mysql_root -e "INSERT INTO ringgroups (id, name, timeout, strategy, did_id, user_id, created_at, updated_at)
                VALUES (900001, 'TEST ring group', 40, '$([ "$CASE" = ringgroup ] && echo linear || echo ringall)', 0, 900002, NOW(), NOW());
                INSERT INTO ringgroups_devices (ringgroup_id, device_id, priority, created_at, updated_at)
                VALUES (900001, 900001, 1, NOW(), NOW()), (900001, 900003, 2, NOW(), NOW());
                INSERT INTO dialplans (id, name, dptype, data1, user_id) VALUES (900001, 'TEST ring group', 'ringgroup', '900001', 900002);
                UPDATE dids SET device_id = 0, dialplan_id = 900001 WHERE id = 900001" ;;
  # a pretend call of the owner's in progress (no channel), answered 60 s ago at 1.2/min: 1.2 spent of 1
  ownerspent) mysql_root -e "INSERT INTO activecalls (server_id, uniqueid, start_time, answer_time, user_id, user_rate)
                VALUES (1, 'test-owner', UTC_TIMESTAMP(), UTC_TIMESTAMP() - INTERVAL 60 SECOND, 900002, 1.2)" ;;
  # same at 6/min (0.1 a second), counting from 8 s from now (about when the DID call starts):
  # the owner's balance of 1 is used up about 10 s into the DID call
  ownercut)   mysql_root -e "INSERT INTO activecalls (server_id, uniqueid, start_time, answer_time, user_id, user_rate)
                VALUES (1, 'test-owner', UTC_TIMESTAMP(), UTC_TIMESTAMP() + INTERVAL 8 SECOND, 900002, 6)" ;;
  *) echo "unknown case $CASE"; exit 1 ;;
esac

echo "== services"
docker compose --profile test up -d --wait engine asterisk sipp-provider sipp-phone >/dev/null 2>&1
for i in $(seq 1 30); do
  docker compose exec -T asterisk asterisk -rx "pjsip show endpoint test_did_dest" 2>/dev/null | grep -q "Endpoint:  test_did_dest" && break
  sleep 1
done
docker compose exec -T asterisk asterisk -rx "dialplan reload" >/dev/null
sleep 4   # the engine reloads its list of active DID numbers every 3 s

before=$(mysql_root -N -e "SELECT IFNULL(MAX(id),0) FROM calls")
if [ "$CASE" = customer ]; then
  echo "== test_phone (customer) calls the DID"
  docker compose exec -T sipp-phone sipp 172.30.0.10:5060 -sf /scenarios/phone_call.xml \
    -s test_phone -au test_phone -ap "$MOR_TEST_DEVICE_SECRET" -key dst "$DID" -d "$TALK_MS" \
    -i 172.30.0.21 -p 5070 -m 1 -timeout 60s -timeout_error -nostdin \
    >/dev/null 2>&1 && echo "SIPp: scenario finished" || echo "SIPp: call not completed"
else
  echo "== provider calls the DID"
  docker compose exec -T sipp-provider sipp 172.30.0.10:5060 -sn uac -s "$DID" -d "$TALK_MS" \
    -i 172.30.0.20 -p 5062 -m 1 -timeout 60s -timeout_error -nostdin \
    >/dev/null 2>&1 && echo "SIPp: call answered and finished" || echo "SIPp: call not answered (expected for refusals)"
fi
sleep 1

echo "== new calls rows"
mysql_root -t -e "SELECT id, disposition, hangupcause hgc, billsec, src_device_id src_dev, user_id, provider_id prov,
    user_price, did_id, dst_user_id, dst_device_id dst_dev, did_provider_id did_prov, did_billsec,
    did_owner_billsec own_bs, did_prov_billsec prov_bs, did_price, did_inc_price, did_prov_price
  FROM calls WHERE id > $before ORDER BY id"
echo "== DID owner balance after the call (was 1, or 0 for lowbalance)"
mysql_root -N -e "SELECT balance FROM users WHERE id = 900002"
echo "== active calls left for the DID (should be none; 1 for the limit test)"
mysql_root -N -e "SELECT COUNT(*) FROM activecalls WHERE did_id = 900001"
mysql_root -e "DELETE FROM activecalls WHERE uniqueid IN ('test-limit', 'test-owner')"
echo "== engine log"
docker compose logs --no-log-prefix --since 90s engine | grep -E "route|cdr|balance check" | tail -3
if [ "$CASE" = ringgroup ] || [ "$CASE" = ringall ]; then
  echo "== phones rung (Asterisk)"
  docker compose logs --no-log-prefix --since 90s asterisk | grep -oE "Dial\(\"[^\"]*\", \"PJSIP/[^,]*,[0-9]*|Called PJSIP/[a-z_]*|PJSIP/[a-z_]*-[0-9a-f]* (answered|is busy|is circuit-busy)|Everyone is busy/congested" | sed 's/\x1b\[[0-9;]*m//g' | tail -8
fi
