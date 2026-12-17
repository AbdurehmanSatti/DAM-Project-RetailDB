/* =====================================================================
   11_backup_report.sql
   DAM Semester Project - Phase 7, Step 4: backup size and duration (from msdb)

   Run any time (best: after the Agent jobs have run for a while, and again
   just before the report/demo). Copy the first grid into Excel for the chart.
   ===================================================================== */

USE msdb;
GO

-- Screenshot 1 (main): comparison per backup type
SELECT  CASE bs.type WHEN 'D' THEN '1. FULL' WHEN 'I' THEN '2. DIFF' WHEN 'L' THEN '3. LOG' END AS BackupType,
        COUNT(*)                                                                AS Backups,
        CAST(AVG(bs.backup_size)            / 1048576.0 AS DECIMAL(10,2))      AS AvgSizeMB,
        CAST(AVG(bs.compressed_backup_size) / 1048576.0 AS DECIMAL(10,2))      AS AvgCompressedMB,
        CAST(100.0 - 100.0 * SUM(bs.compressed_backup_size) / NULLIF(SUM(bs.backup_size), 0)
             AS DECIMAL(5,1))                                                   AS CompressionSavedPct,
        CAST(AVG(DATEDIFF(SECOND, bs.backup_start_date, bs.backup_finish_date) * 1.0) AS DECIMAL(10,1)) AS AvgDurationSec,
        MIN(DATEDIFF(SECOND, bs.backup_start_date, bs.backup_finish_date))     AS MinDurationSec,
        MAX(DATEDIFF(SECOND, bs.backup_start_date, bs.backup_finish_date))     AS MaxDurationSec
FROM    msdb.dbo.backupset AS bs
WHERE   bs.database_name = N'RetailDB'
GROUP BY bs.type
ORDER BY BackupType;

-- Screenshot 2 (appendix): every backup
SELECT  CASE bs.type WHEN 'D' THEN 'FULL' WHEN 'I' THEN 'DIFF' WHEN 'L' THEN 'LOG' END AS BackupType,
        bs.backup_start_date                                                 AS StartedAt,
        DATEDIFF(SECOND, bs.backup_start_date, bs.backup_finish_date)        AS DurationSec,
        CAST(bs.backup_size            / 1048576.0 AS DECIMAL(10,2))         AS SizeMB,
        CAST(bs.compressed_backup_size / 1048576.0 AS DECIMAL(10,2))         AS CompressedMB,
        bs.user_name                                                         AS TakenBy,
        mf.physical_device_name                                              AS BackupFile
FROM    msdb.dbo.backupset         AS bs
JOIN    msdb.dbo.backupmediafamily AS mf ON mf.media_set_id = bs.media_set_id
WHERE   bs.database_name = N'RetailDB'
ORDER BY bs.backup_start_date;

-- Screenshot 3: total space used by the backup files, per type
SELECT  CASE bs.type WHEN 'D' THEN 'FULL' WHEN 'I' THEN 'DIFF' WHEN 'L' THEN 'LOG' END AS BackupType,
        CAST(SUM(bs.compressed_backup_size) / 1048576.0 AS DECIMAL(10,2))     AS TotalOnDiskMB
FROM    msdb.dbo.backupset AS bs
WHERE   bs.database_name = N'RetailDB'
GROUP BY bs.type;
GO
