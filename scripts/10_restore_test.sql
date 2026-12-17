/* =====================================================================
   10_restore_test.sql
   DAM Semester Project - Phase 7, Step 3: testing the backup plan

   Scenario: someone runs  DELETE FROM dbo.Payments  without a WHERE clause.
   All 465,000+ payment rows are gone. We recover WITHOUT touching the live
   database:
     1. Normal sales, routine LOG backup
     2. Note the "last good moment", then the accident happens
     3. LOG backup after the accident (it contains the moment we want)
     4. Build the restore sequence automatically from msdb
        (latest FULL -> latest DIFF -> every LOG after it, in LSN order)
     5. Restore it as a NEW database, RetailDB_Restore, stopping at the last
        good moment (STOPAT) = point-in-time restore. The time taken = our RTO.
     6. Prove it: row counts (live vs restored) + DBCC CHECKDB
     7. Repair the live database by copying the payments back

   Run the whole file with F5 (~2-5 minutes). Re-runnable.
   Requires 08_backups.sql (procedures + first full backup) to have run.
   ===================================================================== */

USE master;
GO
SET NOCOUNT ON;
GO

/* ---------- 0. Remove the restored copy from a previous run ---------- */
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = N'RetailDB_Restore' AND state_desc = N'ONLINE')
    ALTER DATABASE RetailDB_Restore SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
IF DB_ID(N'RetailDB_Restore') IS NOT NULL
    DROP DATABASE RetailDB_Restore;     -- also works if a failed run left it "Restoring..."
GO

-- Session temp tables keep values between the batches of this script
DROP TABLE IF EXISTS #RestoreTest;
DROP TABLE IF EXISTS #RestorePlan;
CREATE TABLE #RestoreTest (Item VARCHAR(40) PRIMARY KEY, Value NVARCHAR(100));
CREATE TABLE #RestorePlan (Seq INT PRIMARY KEY, BackupType VARCHAR(4), BackupFile NVARCHAR(400),
                           BackupFinished DATETIME, RestoreCommand NVARCHAR(MAX), ElapsedMs DECIMAL(12,1));
GO

/* ---------- 1. Normal business + routine log backup ---------- */
RAISERROR('--- 1. Normal sales + routine LOG backup ---', 0, 1) WITH NOWAIT;
EXEC RetailDB.dbo.usp_SimulateSales @Orders = 300;
EXEC dbo.usp_BackupRetailDB @Type = 'LOG';
GO

/* ---------- 2. Last good moment, then the accident ---------- */
RAISERROR('--- 2. The accident: DELETE without WHERE ---', 0, 1) WITH NOWAIT;

DECLARE @good DATETIME2(3) = SYSDATETIME();
INSERT INTO #RestoreTest VALUES
    ('LastGoodMoment', CONVERT(NVARCHAR(30), @good, 126)),
    ('PaymentsBeforeAccident', (SELECT CAST(COUNT(*) AS NVARCHAR(20)) FROM RetailDB.dbo.Payments));

WAITFOR DELAY '00:00:03';

DELETE FROM RetailDB.dbo.Payments;            -- oops: forgot the WHERE clause

INSERT INTO #RestoreTest VALUES
    ('AccidentAt', CONVERT(NVARCHAR(30), SYSDATETIME(), 126)),
    ('PaymentsAfterAccident', (SELECT CAST(COUNT(*) AS NVARCHAR(20)) FROM RetailDB.dbo.Payments));
GO

/* ---------- 3. Log backup that contains the accident ---------- */
RAISERROR('--- 3. LOG backup after the accident ---', 0, 1) WITH NOWAIT;
WAITFOR DELAY '00:00:02';
EXEC dbo.usp_BackupRetailDB @Type = 'LOG';

SELECT * FROM #RestoreTest;                    -- screenshot: the timeline
GO

/* ---------- 4 + 5. Build the restore sequence from msdb and run it ---------- */
RAISERROR('--- 4. Building the restore sequence from msdb ---', 0, 1) WITH NOWAIT;

DECLARE @good DATETIME2(3) = (SELECT CAST(Value AS DATETIME2(3)) FROM #RestoreTest WHERE Item = 'LastGoodMoment');
DECLARE @full INT, @fullCkpt NUMERIC(25,0), @fullLast NUMERIC(25,0),
        @diff INT, @baseLast NUMERIC(25,0), @stopLogStart DATETIME, @move NVARCHAR(MAX);

-- Latest FULL backup finished before the good moment
SELECT TOP (1) @full = backup_set_id, @fullCkpt = checkpoint_lsn, @fullLast = last_lsn
FROM   msdb.dbo.backupset
WHERE  database_name = N'RetailDB' AND type = 'D' AND is_copy_only = 0 AND backup_finish_date < @good
ORDER BY backup_finish_date DESC;

-- Latest DIFF based on that FULL, finished before the good moment
SELECT TOP (1) @diff = backup_set_id, @baseLast = last_lsn
FROM   msdb.dbo.backupset
WHERE  database_name = N'RetailDB' AND type = 'I' AND differential_base_lsn = @fullCkpt AND backup_finish_date < @good
ORDER BY backup_finish_date DESC;

IF @diff IS NULL SET @baseLast = @fullLast;

-- The first LOG backup started after the good moment contains that moment
SELECT @stopLogStart = MIN(backup_start_date)
FROM   msdb.dbo.backupset
WHERE  database_name = N'RetailDB' AND type = 'L' AND backup_start_date > @good;

IF @full IS NULL OR @stopLogStart IS NULL
BEGIN
    RAISERROR('Cannot build a restore sequence: a FULL backup before, or a LOG backup after, the good moment is missing.', 16, 1);
    RETURN;
END;

-- The plan: FULL, (DIFF), then every LOG after the base, in LSN order, up to the stop log
INSERT INTO #RestorePlan (Seq, BackupType, BackupFile, BackupFinished)
SELECT ROW_NUMBER() OVER (ORDER BY x.Ord, x.FirstLsn), x.BackupType, x.BackupFile, x.Finished
FROM (
    SELECT 1 AS Ord, bs.first_lsn AS FirstLsn, 'FULL' AS BackupType, mf.physical_device_name AS BackupFile, bs.backup_finish_date AS Finished
    FROM   msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily mf ON mf.media_set_id = bs.media_set_id
    WHERE  bs.backup_set_id = @full
    UNION ALL
    SELECT 2, bs.first_lsn, 'DIFF', mf.physical_device_name, bs.backup_finish_date
    FROM   msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily mf ON mf.media_set_id = bs.media_set_id
    WHERE  bs.backup_set_id = @diff
    UNION ALL
    SELECT 3, bs.first_lsn, 'LOG', mf.physical_device_name, bs.backup_finish_date
    FROM   msdb.dbo.backupset bs JOIN msdb.dbo.backupmediafamily mf ON mf.media_set_id = bs.media_set_id
    WHERE  bs.database_name = N'RetailDB' AND bs.type = 'L' AND bs.is_copy_only = 0
      AND  bs.database_backup_lsn = @fullCkpt           -- logs taken after this full
      AND  bs.last_lsn > @baseLast                      -- not already covered by the full/diff
      AND  bs.backup_start_date <= @stopLogStart        -- stop at the log that contains the good moment
) AS x;

-- New file names for the copy: ...\RetailDB*.mdf/.ndf/.ldf  ->  ...\RetailDB_Restore*
SELECT @move = STRING_AGG(CONVERT(NVARCHAR(MAX),
                   N'MOVE N''' + logical_name + N''' TO N''' + REPLACE(physical_name, N'\RetailDB', N'\RetailDB_Restore') + N''''),
               N', ')
FROM   msdb.dbo.backupfile
WHERE  backup_set_id = @full AND is_present = 1;

RAISERROR('--- 5. Restoring RetailDB_Restore to the last good moment (STOPAT) ---', 0, 1) WITH NOWAIT;

DECLARE @seq INT = 1, @max INT = (SELECT MAX(Seq) FROM #RestorePlan),
        @type VARCHAR(4), @path NVARCHAR(400), @sql NVARCHAR(MAX),
        @stopat NVARCHAR(30) = CONVERT(NVARCHAR(30), @good, 126),
        @t0 DATETIME2(3) = SYSDATETIME(), @s0 DATETIME2(3);

WHILE @seq <= @max
BEGIN
    SELECT @type = BackupType, @path = BackupFile FROM #RestorePlan WHERE Seq = @seq;

    SET @sql = CASE @type
        WHEN 'FULL' THEN N'RESTORE DATABASE RetailDB_Restore FROM DISK = N''' + @path + N''' WITH '
                         + @move + N', CHECKSUM, NORECOVERY, STATS = 25;'
        WHEN 'DIFF' THEN N'RESTORE DATABASE RetailDB_Restore FROM DISK = N''' + @path + N''' WITH CHECKSUM, NORECOVERY;'
        ELSE             N'RESTORE LOG RetailDB_Restore FROM DISK = N''' + @path + N''' WITH CHECKSUM, '
                         + CASE WHEN @seq = @max
                                THEN N'STOPAT = ''' + @stopat + N''', RECOVERY;'    -- last step: stop + bring online
                                ELSE N'NORECOVERY;' END
    END;

    PRINT @sql;
    SET @s0 = SYSDATETIME();
    EXEC (@sql);
    UPDATE #RestorePlan
    SET    RestoreCommand = @sql, ElapsedMs = DATEDIFF(MILLISECOND, @s0, SYSDATETIME())
    WHERE  Seq = @seq;

    SET @seq += 1;
END

INSERT INTO #RestoreTest VALUES
    ('RestoreStepsApplied',   CAST(@max AS NVARCHAR(10))),
    ('TotalRestoreSeconds',   CAST(CAST(DATEDIFF(MILLISECOND, @t0, SYSDATETIME()) / 1000.0 AS DECIMAL(10,1)) AS NVARCHAR(20))),
    ('RTO_TargetSeconds',     N'3600');
GO

/* ---------- 6. Prove the restore worked ---------- */
RAISERROR('--- 6. Verification: row counts + DBCC CHECKDB ---', 0, 1) WITH NOWAIT;

-- Screenshot: every restore step that was run
SELECT Seq, BackupType, BackupFinished, ElapsedMs, BackupFile, RestoreCommand
FROM   #RestorePlan ORDER BY Seq;

-- Screenshot: both databases are online
SELECT name AS DatabaseName, state_desc AS State, recovery_model_desc AS RecoveryModel
FROM   sys.databases WHERE name IN (N'RetailDB', N'RetailDB_Restore');

-- Screenshot: row counts, live (after the accident) vs restored (last good moment)
WITH live AS (
    SELECT t.name AS TableName, SUM(p.rows) AS TotalRows
    FROM   RetailDB.sys.tables t JOIN RetailDB.sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
    WHERE  t.schema_id = 1 AND t.is_ms_shipped = 0 GROUP BY t.name),
rest AS (
    SELECT t.name AS TableName, SUM(p.rows) AS TotalRows
    FROM   RetailDB_Restore.sys.tables t JOIN RetailDB_Restore.sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0, 1)
    WHERE  t.schema_id = 1 AND t.is_ms_shipped = 0 GROUP BY t.name)
SELECT COALESCE(l.TableName, r.TableName) AS TableName,
       l.TotalRows                         AS RetailDB_Live,
       r.TotalRows                         AS RetailDB_Restore,
       CASE WHEN l.TotalRows = r.TotalRows THEN 'same' ELSE 'DIFFERENT' END AS Comparison
FROM   live l FULL JOIN rest r ON r.TableName = l.TableName
ORDER BY TableName;

-- Exact payment counts
SELECT (SELECT Value FROM #RestoreTest WHERE Item = 'PaymentsBeforeAccident') AS Payments_BeforeAccident,
       (SELECT COUNT(*) FROM RetailDB.dbo.Payments)                          AS Payments_Live_Now,
       (SELECT COUNT(*) FROM RetailDB_Restore.dbo.Payments)                  AS Payments_Restored;

-- Consistency check of the restored database (no output in Messages = no errors)
DBCC CHECKDB (N'RetailDB_Restore') WITH NO_INFOMSGS, ALL_ERRORMSGS;
SELECT CASE WHEN @@ERROR = 0
            THEN 'DBCC CHECKDB: 0 allocation errors, 0 consistency errors'
            ELSE 'DBCC CHECKDB REPORTED ERRORS - see the Messages tab' END AS CheckDbResult;

-- Screenshot: timeline + RTO
SELECT * FROM #RestoreTest;

-- Screenshot: restore history recorded by SQL Server
SELECT  rh.restore_date                        AS RestoredAt,
        rh.destination_database_name           AS RestoredAs,
        CASE rh.restore_type WHEN 'D' THEN 'FULL' WHEN 'I' THEN 'DIFF' WHEN 'L' THEN 'LOG' ELSE rh.restore_type END AS RestoreType,
        rh.stop_at                             AS StopAt,
        mf.physical_device_name                AS FromFile
FROM    msdb.dbo.restorehistory    AS rh
JOIN    msdb.dbo.backupset         AS bs ON bs.backup_set_id = rh.backup_set_id
JOIN    msdb.dbo.backupmediafamily AS mf ON mf.media_set_id  = bs.media_set_id
WHERE   rh.destination_database_name = N'RetailDB_Restore'
ORDER BY rh.restore_history_id;
GO

/* ---------- 7. Repair the live database: copy the lost payments back ---------- */
RAISERROR('--- 7. Repairing RetailDB: copying payments back from RetailDB_Restore ---', 0, 1) WITH NOWAIT;

SET IDENTITY_INSERT RetailDB.dbo.Payments ON;      -- keep the original PaymentID values

INSERT INTO RetailDB.dbo.Payments (PaymentID, OrderID, PaymentDate, Amount, PaymentMethod)
SELECT PaymentID, OrderID, PaymentDate, Amount, PaymentMethod
FROM   RetailDB_Restore.dbo.Payments;

SET IDENTITY_INSERT RetailDB.dbo.Payments OFF;

SELECT (SELECT COUNT(*) FROM RetailDB.dbo.Payments)         AS Payments_Live_AfterRepair,
       (SELECT COUNT(*) FROM RetailDB_Restore.dbo.Payments) AS Payments_Restored;
GO
