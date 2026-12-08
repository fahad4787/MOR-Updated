-- Ring.Guru instead of "MOR" in texts staff and customers read (owner, 2026-12-08: rename everywhere
-- it is visible). Only the product name changes; codes and meaning stay the same.
-- Hang-up reason texts (Calls → call details): 200, 208, 247.
UPDATE hangupcausecodes SET description = REPLACE(description, '200 - MOR cannot determine', '200 - Ring.Guru cannot determine') WHERE code = 200;
UPDATE hangupcausecodes SET description = REPLACE(description, '208 - MOR can not make', '208 - Ring.Guru can not make') WHERE code = 208;
UPDATE hangupcausecodes SET description = REPLACE(description, 'was disabled by MOR because', 'was disabled by Ring.Guru because') WHERE code = 247;
-- Emails "Payment notification" (Settings → Emails), sent to the admin.
UPDATE emails SET body = REPLACE(REPLACE(body,
    'MOR has received a payment notification', 'Ring.Guru has received a payment notification'),
    '(your email in MOR)', '(your email in Ring.Guru)')
WHERE name IN ('payment_notification_integrations', 'payment_notification_regular');
