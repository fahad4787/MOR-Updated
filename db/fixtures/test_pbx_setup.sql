-- Local test data for phone-to-phone calls, voicemail and feature codes (scripts/test-pbx-call.sh).
-- Run after test_call_setup.sql and test_did_setup.sql. Ids 900004.., never used by real data.
--   device test_vm_phone, extension 900004: never registered (offline), owned by test_did_owner;
--   its call flows send busy / no answer / unreachable calls to its voicemail box 900004.
--   Then the script asks the web app to build the dial plan rows (extlines) of the test devices.

DELETE FROM callflows       WHERE device_id BETWEEN 900001 AND 900099;
DELETE FROM voicemail_boxes WHERE device_id BETWEEN 900001 AND 900099;
DELETE FROM extlines        WHERE device_id BETWEEN 900001 AND 900099;
DELETE FROM devices         WHERE id = 900004;

INSERT INTO devices (id, name, host, secret, context, extension, username, device_type, user_id,
                     allow, nat, `qualify`, dtmfmode, location_id, description, timeout)
VALUES (900004, 'test_vm_phone', 'dynamic', SHA1(RANDOM_BYTES(16)), 'mor_local', '900004', 'test_vm_phone', 'SIP', 900002,
        'alaw;ulaw', 'yes', 'no', 'rfc2833', 1, 'TEST phone that is never online (voicemail)', 20);

-- the same four call flows the web app makes for a new device
INSERT INTO callflows (device_id, cf_type, priority, action, data, data2, data3, data4) VALUES
  (900001, 'before_call', 1, 'empty', NULL, NULL, 1, NULL),
  (900001, 'busy',        1, 'empty', NULL, NULL, 1, NULL),
  (900001, 'no_answer',   1, 'empty', NULL, NULL, 1, NULL),
  (900001, 'failed',      1, 'empty', NULL, NULL, 1, NULL),
  (900003, 'before_call', 1, 'empty', NULL, NULL, 1, NULL),
  (900003, 'busy',        1, 'empty', NULL, NULL, 1, NULL),
  (900003, 'no_answer',   1, 'empty', NULL, NULL, 1, NULL),
  (900003, 'failed',      1, 'empty', NULL, NULL, 1, NULL),
  (900004, 'before_call', 1, 'empty',     NULL, NULL, 1, NULL),
  (900004, 'busy',        1, 'voicemail', '',   '',   1, ''),
  (900004, 'no_answer',   1, 'voicemail', '',   '',   1, ''),
  (900004, 'failed',      1, 'voicemail', '',   '',   1, '');

-- voicemail boxes like the real ones (PIN empty = asked for none in the old setup; the test box has 0000)
INSERT INTO voicemail_boxes (context, mailbox, password, fullname, email, pager, tz, dialout, callback, device_id) VALUES
  ('default', '900001', '',     'TEST phone',          '', '', 'central', '', '', 900001),
  ('default', '900004', '0000', 'TEST voicemail phone', '', '', 'central', '', '', 900004);
