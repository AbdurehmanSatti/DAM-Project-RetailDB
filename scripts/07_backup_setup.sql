/* =====================================================================
   07_backup_setup.sql
   DAM Semester Project - Phase 6 (Rubric item 4a: backup plan design, 2 marks)

   Prepares RetailDB for the backup plan:
     1. Shows the current recovery model (SIMPLE, from Phase 2)
     2. Proves a LOG backup is impossible under SIMPLE        (error 4208)
     3. Switches the database to the FULL recovery model
     4. Proves a LOG backup still fails until the first FULL backup exists (error 4214)
     5. Turns on backup COMPRESSION and CHECKSUM as server defaults

   Run the whole file with F5. Screenshot each result grid.
   ===================================================================== */

USE master;
GO
SET NOCOUNT ON;
GO

/* ---------- 1. Current state ---------- */
PRINT '--- 1. Current state ---';
SELECT  name                 AS DatabaseName,
        recovery_model_desc  AS RecoveryModel,
        log_reuse_wait_desc  AS LogReuseWait
FROM    sys.databases
WHERE   name = N'RetailDB';

SELECT  COUNT(*) AS BackupsTakenSoFar        -- expect 0: this database has never been backed up
FROM    msdb.dbo.backupset
WHERE   database_name = N'RetailDB';
GO

/* ---------- 2. SIMPLE recovery: log backups are not allowed ---------- */
PRINT '--- 2. Log backup under SIMPLE ---';
BEGIN TRY
    BACKUP LOG RetailDB TO DISK = N'NUL';     -- NUL = discard; this is expected to fail
END TRY
BEGIN CATCH
    SELECT 'SIMPLE'          AS RecoveryModel,
           ERROR_NUMBER()    AS ErrorNumber,   -- 4208
           ERROR_MESSAGE()   AS ErrorMessage;
END CATCH;
GO

/* ---------- 3. Switch to FULL recovery ---------- */
PRINT '--- 3. ALTER DATABASE ... SET RECOVERY FULL ---';
ALTER DATABASE RetailDB SET RECOVERY FULL;
GO

/* ---------- 4. FULL, but no full backup yet: the log chain has not started ---------- */
PRINT '--- 4. Log backup under FULL before the first full backup ---';
BEGIN TRY
    BACKUP LOG RetailDB TO DISK = N'NUL';     -- expected to fail
END TRY
BEGIN CATCH
    SELECT 'FULL (no full backup yet)' AS RecoveryModel,
           ERROR_NUMBER()    AS ErrorNumber,   -- 4214
           ERROR_MESSAGE()   AS ErrorMessage;
END CATCH;
/* Until the first FULL backup, the database still behaves like SIMPLE
   ("pseudo-simple"): the log is reused at each checkpoint. The first full
   backup in Phase 7 starts the backup chain. */
GO

/* ---------- 5. Server defaults: compress and checksum every backup ---------- */
PRINT '--- 5. Backup compression + checksum defaults ---';
EXEC sp_configure 'backup compression default', 1;  RECONFIGURE;
EXEC sp_configure 'backup checksum default',    1;  RECONFIGURE;
GO

/* ---------- Verification (screenshot) ---------- */
SELECT  name                 AS DatabaseName,
        recovery_model_desc  AS RecoveryModel,       -- FULL
        log_reuse_wait_desc  AS LogReuseWait
FROM    sys.databases
WHERE   name = N'RetailDB';

SELECT  name, value_in_use
FROM    sys.configurations
WHERE   name IN (N'backup compression default', N'backup checksum default');

GO

-- Size of the data and log files (the full backup will be roughly the used data size, compressed)
USE RetailDB;   -- FILEPROPERTY works on the current database
GO
SELECT  type_desc                                       AS FileType,
        COUNT(*)                                        AS Files,
        SUM(size) * 8 / 1024                            AS AllocatedMB,
        SUM(FILEPROPERTY(name, 'SpaceUsed')) * 8 / 1024 AS UsedMB
FROM    sys.database_files
GROUP BY type_desc;
GO
