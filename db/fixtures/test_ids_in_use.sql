-- scripts/test-live-call.sh: how many rows on the exact ids the test uses (900001/900002) are NOT the test's own.
-- Anything above 0 is real data the test cleanup would delete, so the test stops first.
SELECT (SELECT COUNT(*) FROM users     WHERE id = 900001 AND username <> 'test_caller')
     + (SELECT COUNT(*) FROM devices   WHERE id IN (900001, 900002) AND name NOT IN ('test_phone', 'prov_test'))
     + (SELECT COUNT(*) FROM providers WHERE id = 900001 AND name <> 'TEST SIPp provider')
     + (SELECT COUNT(*) FROM tariffs   WHERE id IN (900001, 900002) AND name NOT LIKE 'TEST %')
     + (SELECT COUNT(*) FROM rates     WHERE id IN (900001, 900002) AND tariff_id NOT IN (900001, 900002))
     + (SELECT COUNT(*) FROM lcrs      WHERE id = 900001 AND name <> 'TEST LCR')
     + (SELECT COUNT(*) FROM calls     WHERE user_id = 900001 AND src_device_id <> 900001);
