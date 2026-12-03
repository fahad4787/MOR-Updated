-- Indexes for the call engine's billing checks (day 4). Additions only: every old index stays.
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

-- device call limit: count the device's calls in progress
CALL mor_add_index('activecalls', 'src_device_id_index', 'src_device_id');

DROP PROCEDURE mor_add_index;
