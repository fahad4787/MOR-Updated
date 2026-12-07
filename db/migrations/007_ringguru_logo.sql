-- Company logo: Ring.Guru (product of Fixelcloud) instead of the old company's logo (6060.jpg)
-- and the Kolmisoft MOR logos, which were removed from web/public/images/logo.
-- A different logo can still be uploaded in Settings → Setup → Logo.
UPDATE conflines SET value = 'logo/ringguru_logo.png'
WHERE name = 'Logo_Picture' AND value IN ('logo/6060.jpg', 'logo/6060.jpeg', 'logo/mor_logo.png', 'logo/mor_logo.jpg', 'logo/kolmisoft.png', 'logo/kolmisoft_logo.jpg');
