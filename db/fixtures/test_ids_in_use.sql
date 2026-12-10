-- scripts/test-live-call.sh: how many rows in the test id range (900001-900099) are NOT the test's own.
-- Anything above 0 is real data the test cleanup would delete, so the test stops first.
SELECT (SELECT COUNT(*) FROM users     WHERE id BETWEEN 900001 AND 900099 AND username <> 'test_caller')
     + (SELECT COUNT(*) FROM devices   WHERE id BETWEEN 900001 AND 900099 AND name NOT IN ('test_phone', 'prov_test'))
     + (SELECT COUNT(*) FROM providers WHERE id BETWEEN 900001 AND 900099 AND name <> 'TEST SIPp provider')
     + (SELECT COUNT(*) FROM tariffs   WHERE id BETWEEN 900001 AND 900099 AND name NOT LIKE 'TEST %')
     + (SELECT COUNT(*) FROM rates     WHERE id BETWEEN 900001 AND 900099 AND tariff_id NOT IN (900001, 900002))
     + (SELECT COUNT(*) FROM lcrs      WHERE id BETWEEN 900001 AND 900099 AND name <> 'TEST LCR');
