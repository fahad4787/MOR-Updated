-- Indexes for the call engine's per-call queries (day 3). Additions only: every old index stays.
-- Safe to run again (skips indexes that already exist).

DROP PROCEDURE IF EXISTS mor_add_index;
DELIMITER //
CREATE PROCEDURE mor_add_index(t VARCHAR(64), i VARCHAR(64), cols VARCHAR(255))
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.statistics
                 WHERE table_schema = DATABASE() AND table_name = t AND index_name = i) THEN
    SET @s = CONCAT('ALTER TABLE `', t, '` ADD INDEX `', i, '` (', cols, ')');
    PREPARE st FROM @s; EXECUTE st; DEALLOCATE PREPARE st;
  END IF;
END //
DELIMITER ;

-- provider rate lookup: tariff + every prefix of the dialled number
CALL mor_add_index('rates', 'tariff_prefix', 'tariff_id, prefix');
-- localisation rules of the caller's location
CALL mor_add_index('locationrules', 'location_type_enabled', 'location_id, lr_type, enabled');
-- provider number rules (tech prefixes)
CALL mor_add_index('providerrules', 'provider_type_enabled', 'provider_id, pr_type, enabled');
-- holidays (free days) by date
CALL mor_add_index('days', 'date_index', 'date');

DROP PROCEDURE mor_add_index;
