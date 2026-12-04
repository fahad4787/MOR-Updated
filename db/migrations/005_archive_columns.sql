-- Archive tables get the columns the live tables have. calls_old (old server too) lacked the
-- DID billing seconds, forwarded DID and P-Asserted-Identity columns, so the nightly archive
-- (engine/archive.go, old mor_archive_old_calls) silently dropped them; call_details_old lacked
-- the packet capture columns. Same types and defaults as in calls / call_details.
ALTER TABLE calls_old
  ADD COLUMN `pai` varchar(80) DEFAULT NULL,
  ADD COLUMN `did_owner_billsec` int DEFAULT '0',
  ADD COLUMN `did_inc_billsec` int DEFAULT '0',
  ADD COLUMN `did_prov_billsec` int DEFAULT '0',
  ADD COLUMN `forwarded_call_did_id` int DEFAULT '0';
ALTER TABLE call_details_old
  ADD COLUMN `pcap` blob,
  ADD COLUMN `pcap_graph` blob,
  ADD COLUMN `pcap_text` text;
