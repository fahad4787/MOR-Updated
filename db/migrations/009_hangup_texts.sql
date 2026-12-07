-- Hang-up reason texts (Calls → call details) pointed to Kolmisoft's online manual, and two asked
-- the reader to contact Kolmisoft about a serial key or a purchase (licence of the old call engine,
-- which the new engine does not have). Keep the advice, drop the Kolmisoft parts.
UPDATE hangupcausecodes SET description =
  REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(description,
    'Call Tracing is best tool to troubleshoot this problem. For more info consult online manual at wiki.kolmisoft.com', 'Call Tracing is the best tool to troubleshoot this problem.'),
    'For more information please use Call Tracing or consult online manual at wiki.kolmisoft.com', 'For more information please use Call Tracing.'),
    '<br>For more information please consult online manual at wiki.kolmisoft.com', ''),
    '<br>For more info consult online manual at wiki.kolmisoft.com', ''),
    '<br>Please consult online manual at wiki.kolmisoft.com', ''),
    '<br>If you changed hardware recently, please contact Kolmisoft for new serial key.', ''),
    '<br>Please contact Kolmisoft to purchase the system.', ''),
    'For more information please consult online manual at wiki.kolmisoft.com', '')
WHERE description REGEXP 'kolmisoft';
-- 205 was the old engine's licence check; the new engine never uses it (kept for old call history).
UPDATE hangupcausecodes SET description = '<b>205 - Licence check of the old call engine failed</b><br>Only in calls made on the old system.<br>'
WHERE code = 205;
