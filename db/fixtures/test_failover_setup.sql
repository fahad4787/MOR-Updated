-- Local test data for provider fail-over and "caller hangs up while ringing" (scripts/test-failover.sh).
-- Run after test_call_setup.sql. Ids from 900001 up, never used by real data. Safe to run again.
-- Two more pretend providers on the same SIPp container (172.30.0.20), on other ports:
--   900002 "TEST provider down"  device prov_fail  port 5064: answers every call with 503 (out of service)
--   900003 "TEST provider rings" device prov_ring  port 5066: rings and never answers
-- Both use the TEST provider tariff (prefix 370). The script puts them into TEST LCR per test case.

INSERT INTO devices (id, name, host, secret, context, ipaddr, port, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description, insecure)
VALUES (900004, 'prov_fail', '172.30.0.20', '', 'mor', '172.30.0.20', 5064, 'prov_fail', '', 'SIP', -1,
        'alaw;ulaw', 'no', 'no', 'rfc2833', 1, 'TEST provider down (SIPp 503)', 'port,invite'),
       (900005, 'prov_ring', '172.30.0.20', '', 'mor', '172.30.0.20', 5066, 'prov_ring', '', 'SIP', -1,
        'alaw;ulaw', 'no', 'no', 'rfc2833', 1, 'TEST provider rings (SIPp)', 'port,invite');
INSERT INTO providers (id, name, tech, channel, login, password, server_ip, port, tariff_id, device_id, cut_a, add_a,
                       timeout, active, user_id, priority, interpret_noanswer_as_failed)
VALUES (900002, 'TEST provider down',  'SIP', '', '', '', '172.30.0.20', '5064', 900001, 900004, 0, '', 60, 1, 0, 1, 0),
       (900003, 'TEST provider rings', 'SIP', '', '', '', '172.30.0.20', '5066', 900001, 900005, 0, '', 60, 1, 0, 1, 0);
