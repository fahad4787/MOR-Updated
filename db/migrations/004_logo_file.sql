-- Company logo: the setting pointed to logo/6060.jpeg, but the file (old server too) is
-- logo/6060.jpg, so no logo was shown. Owner's decision 2026-12-04: use the existing file.
UPDATE conflines SET value = 'logo/6060.jpg' WHERE name = 'Logo_Picture' AND value = 'logo/6060.jpeg';
