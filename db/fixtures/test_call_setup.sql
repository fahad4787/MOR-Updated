-- Local test data for call tests (scripts/test-call.sh). Ids from 900001 up, never used by real data.
-- Safe to run again: it removes and re-adds its own rows. The phone password comes in as @test_secret.
--   test_caller (prepaid user, balance 1.00, pays 0.02 per minute to 370) -> device test_phone (registers, context mor_local)
--   LCR "TEST LCR"      -> provider "TEST SIPp provider" (device prov_test = SIPp container 172.30.0.20)
--   provider tariff: prefix 370 (Lithuania) only, so 37060000001 routes and 4930... gets "no provider" (204)

DELETE FROM ratedetails WHERE rate_id BETWEEN 900001 AND 900099;
DELETE FROM rates       WHERE id BETWEEN 900001 AND 900099;
DELETE FROM lcrproviders WHERE lcr_id BETWEEN 900001 AND 900099;
DELETE FROM lcr_timeperiods WHERE main_lcr_id BETWEEN 900001 AND 900099;
DELETE FROM lcrs        WHERE id BETWEEN 900001 AND 900099;
DELETE FROM providers   WHERE id BETWEEN 900001 AND 900099;
DELETE FROM devices     WHERE id BETWEEN 900001 AND 900099;
DELETE FROM users       WHERE id BETWEEN 900001 AND 900099;
DELETE FROM tariffs     WHERE id BETWEEN 900001 AND 900099;

INSERT INTO tariffs (id, name, purpose, owner_id, currency) VALUES
  (900001, 'TEST provider tariff', 'provider', 0, 'USD'),
  (900002, 'TEST user tariff', 'user_wholesale', 0, 'USD');
INSERT INTO rates (id, tariff_id, prefix, destination_id) VALUES
  (900001, 900001, '370', 0),
  (900002, 900002, '370', 0);
INSERT INTO ratedetails (start_time, end_time, rate, connection_fee, rate_id, increment_s, min_time, daytype) VALUES
  ('00:00:00', '23:59:59', 0.0100, 0, 900001, 1, 0, ''),
  ('00:00:00', '23:59:59', 0.0200, 0, 900002, 1, 0, '');

INSERT INTO lcrs (id, name, `order`, user_id) VALUES (900001, 'TEST LCR', 'priority', 0);

INSERT INTO devices (id, name, host, secret, context, ipaddr, port, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description, insecure)
VALUES (900002, 'prov_test', '172.30.0.20', '', 'mor', '172.30.0.20', 5060, 'prov_test', '', 'SIP', -1,
        'alaw;ulaw', 'no', 'no', 'rfc2833', 1, 'TEST SIPp provider', 'port,invite');
INSERT INTO providers (id, name, tech, channel, login, password, server_ip, port, tariff_id, device_id, cut_a, add_a,
                       timeout, active, user_id, priority)
VALUES (900001, 'TEST SIPp provider', 'SIP', '', '', '', '172.30.0.20', '5060', 900001, 900002, 0, '', 60, 1, 0, 1);
INSERT INTO lcrproviders (lcr_id, provider_id, active, priority) VALUES (900001, 900001, 1, 1);

INSERT INTO users (id, username, password, first_name, last_name, usertype, lcr_id, tariff_id, owner_id,
                   balance, postpaid, blocked)
VALUES (900001, 'test_caller', SHA1(RANDOM_BYTES(16)), 'Test', 'Caller', 'user', 900001, 900002, 0, 1, 0, 0);
INSERT INTO devices (id, name, host, secret, context, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description)
VALUES (900001, 'test_phone', 'dynamic', @test_secret, 'mor_local', '900001', 'test_phone', 'SIP', 900001,
        'alaw;ulaw', 'yes', 'no', 'rfc2833', 1, 'TEST phone (SIPp)');
