-- Local test data for incoming DID calls (scripts/test-did-call.sh). Run after test_call_setup.sql.
-- Ids from 900001 up, never used by real data. Safe to run again.
--   DID 999000900001 (test number, not a real one), owned by test_did_owner (balance 1.00),
--   rings device test_did_dest = the SIPp container 172.30.0.20 (it answers every call).
--   DID rates like the real ones: owner pays 0.03/min (6 s steps), provider costs 0.012/min, incoming 0.
--   Calls come from the TEST SIPp provider (device prov_test, provider 900001).

DELETE FROM didrates WHERE did_id BETWEEN 900001 AND 900099;
DELETE FROM dids     WHERE id BETWEEN 900001 AND 900099;
-- ring group test (test-did-call.sh ringgroup / ringall)
DELETE FROM ringgroups_devices WHERE ringgroup_id BETWEEN 900001 AND 900099;
DELETE FROM ringgroups WHERE id BETWEEN 900001 AND 900099;
DELETE FROM dialplans  WHERE id BETWEEN 900001 AND 900099;
DELETE FROM extlines   WHERE exten BETWEEN '900090' AND '900099' AND device_id = 0; -- test ring group steps

INSERT INTO users (id, username, password, first_name, last_name, usertype, lcr_id, tariff_id, owner_id,
                   balance, postpaid, blocked)
VALUES (900002, 'test_did_owner', SHA1(RANDOM_BYTES(16)), 'Test', 'DID owner', 'user', 900001, 900002, 0, 1, 0, 0);
INSERT INTO devices (id, name, host, secret, context, ipaddr, port, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description, insecure, timeout)
VALUES (900003, 'test_did_dest', '172.30.0.20', '', 'mor_local', '172.30.0.20', 5060, '900003', '', 'SIP', 900002,
        'alaw;ulaw', 'no', 'no', 'rfc2833', 1, 'TEST DID destination (SIPp)', 'port,invite', 30);

INSERT INTO dids (id, did, status, user_id, device_id, dialplan_id, provider_id, call_limit, owner_tariff_id)
VALUES (900001, '999000900001', 'active', 900002, 900003, 0, 900001, 0, 0);
INSERT INTO didrates (did_id, rate_type, rate, connection_fee, increment_s, min_time, daytype, start_time, end_time) VALUES
  (900001, 'owner',     0.03,   0, 6, 0, '', '00:00:00', '23:59:59'),
  (900001, 'provider', -0.012,  0, 1, 0, '', '00:00:00', '23:59:59'),
  (900001, 'incoming',  0,      0, 1, 0, '', '00:00:00', '23:59:59');
