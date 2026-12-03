-- Load test data (scripts/load-test.sh). Ids 900101-900199, never used by real data.
-- Needs db/fixtures/test_call_setup.sql first (it adds LCR 900001, user tariff 900002 and the SIPp provider).
-- 50 prepaid users (load_001 ... load_050), one phone each, balance 1000, paying 0.02 per minute to 370.
-- Safe to run again: it removes and re-adds its own rows. The phone password comes in as @test_secret.

DELETE FROM devices WHERE id BETWEEN 900101 AND 900199;
DELETE FROM users   WHERE id BETWEEN 900101 AND 900199;
DELETE FROM activecalls WHERE src_device_id BETWEEN 900101 AND 900199;

INSERT INTO users (id, username, password, first_name, last_name, usertype, lcr_id, tariff_id, owner_id,
                   balance, postpaid, blocked)
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 50)
SELECT 900100 + i, CONCAT('load_', LPAD(i, 3, '0')), SHA1(RANDOM_BYTES(16)), 'Load', CONCAT('Test ', i), 'user',
       900001, 900002, 0, 1000, 0, 0
FROM n;

INSERT INTO devices (id, name, host, secret, context, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description)
WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 50)
SELECT 900100 + i, CONCAT('load_', LPAD(i, 3, '0')), 'dynamic', @test_secret, 'mor_local', CAST(900100 + i AS CHAR),
       CONCAT('load_', LPAD(i, 3, '0')), 'SIP', 900100 + i, 'alaw;ulaw', 'yes', 'no', 'rfc2833', 1, 'LOAD test phone (SIPp)'
FROM n;
