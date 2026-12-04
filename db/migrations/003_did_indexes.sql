-- Indexes for the call engine's billing checks (DID calls). Additions only: every old index stays.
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

-- DID call limit: count the DID's calls in progress
CALL mor_add_index('activecalls', 'did_id_index', 'did_id');
-- ring group calls: the phones of one ring group
CALL mor_add_index('ringgroups_devices', 'ringgroup_id_index', 'ringgroup_id');

DROP PROCEDURE mor_add_index;
