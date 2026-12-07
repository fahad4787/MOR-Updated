-- The development database is a copy of the old server: its settings still carry the old company's
-- name, addresses and support emails. Give it the same names as a fresh install (db/fresh/install.sh):
-- product Ring.Guru, company Fixelcloud. Customers, rates and calls are left as they are (test data).
UPDATE conflines SET value = 'Fixelcloud'      WHERE name = 'Company'             AND owner_id = 0;
UPDATE conflines SET value = 'Ring.Guru'       WHERE name = 'Admin_Browser_Title' AND owner_id = 0;
UPDATE conflines SET value = ' by Fixelcloud'  WHERE name = 'Copyright_Title'     AND owner_id = 0;
UPDATE conflines SET value = 'Ring.Guru'       WHERE name = 'Version' AND owner_id = 0 AND value IN ('Mlk X14', 'MOR X14');  -- footer label
UPDATE conflines SET value = '' WHERE name IN ('Company_Email', 'Exception_Support_Email');
-- Invoice / statement address and bank lines that name the old company or its addresses.
UPDATE conflines SET value = '' WHERE value REGEXP 'teleform|genie|kolmisoft' AND name REGEXP
  '^(Prepaid_)?Invoice_(Address[0-9]|Bank_Details_Line[0-9])$|^SOA_(Address[0-9]|Bank_Details_line_[0-9])$';
-- Currency rates are entered by hand (the old automatic update used Kolmisoft's server).
UPDATE currencies SET curr_update = 0;
-- Email templates signed with the old company's name (same text as db/fresh/build.sql).
UPDATE emails SET body = REPLACE(REPLACE(body, 'GENIE interface', 'web interface'), 'Genie interface', 'web interface')
WHERE name IN ('registration_confirmation_for_admin', 'registration_confirmation_for_admin_gui', 'password_reminder');
UPDATE emails SET body = REPLACE(body, '<p>TELEFORM-GENIE</p>', '<p><%= company %></p>') WHERE name = 'warning_balance_email';
UPDATE emails SET body = REPLACE(REPLACE(body, 'GENIE interface', 'web interface'),
  'https://switch.teleformgenie.com/billing', '<%= login_url %>') WHERE name = 'registration_confirmation_for_user';
UPDATE emails SET body = REPLACE(body, '<p>TELEFORM GENIE</p>', '<p><%= company %></p>') WHERE name IN ('invoices', 'registration_confirmation_for_user');
-- The admin account (id 0) carried the old company's name and mailbox; same as a fresh install.
UPDATE users SET first_name = 'System', last_name = 'Admin' WHERE id = 0 AND CONCAT_WS(' ', first_name, last_name) REGEXP 'teleform|genie';
UPDATE users SET main_email = IF(main_email REGEXP 'teleform', '', main_email),
  billing_email = IF(billing_email REGEXP 'teleform', '', billing_email), noc_email = IF(noc_email REGEXP 'teleform', '', noc_email),
  rates_email = IF(rates_email REGEXP 'teleform', '', rates_email)
WHERE id = 0;
UPDATE addresses a JOIN users u ON u.address_id = a.id SET a.email = '' WHERE u.id = 0 AND a.email REGEXP 'teleform';
