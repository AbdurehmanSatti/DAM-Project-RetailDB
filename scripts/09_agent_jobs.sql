/* =====================================================================
   09_agent_jobs.sql
   DAM Semester Project - Phase 7, Step 2 (Rubric item 4b: automation)

   Automates the Phase 6 backup plan with SQL Server Agent:

     Job                                   Schedule                  Runs
     RetailDB - FULL backup (weekly)       Sunday 01:00              usp_BackupRetailDB 'FULL'
     RetailDB - DIFF backup (daily)        Mon-Sat 01:00             usp_BackupRetailDB 'DIFF'
     RetailDB - LOG backup (15 min)        every 15 minutes, 24/7    usp_BackupRetailDB 'LOG'
     RetailDB - Cleanup old backups        daily 02:00               retention: FULL 28 d, DIFF 14 d, LOG 14 d

   Every job: owner sa (does not depend on a personal login), 1 retry after
   5 minutes, writes to the Windows event log if it fails.
   At the end, each job is started once so the job history has entries now.

   Re-runnable: existing RetailDB jobs are deleted and recreated.
   ===================================================================== */

/* =====================================================================
   1. Retention / cleanup procedure
      xp_delete_file is the same procedure the Maintenance Plan
      "Maintenance Cleanup Task" uses. It only deletes real SQL Server backup
      files, older than the cut-off date, with the given extension.
   ===================================================================== */
USE master;
GO
CREATE OR ALTER PROCEDURE dbo.usp_CleanupRetailDBBackups
    @FullDays INT = 28,
    @DiffDays INT = 14,
    @LogDays  INT = 14
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cut NVARCHAR(19), @hist DATETIME;

    SET @cut = CONVERT(NVARCHAR(19), DATEADD(DAY, -@FullDays, SYSDATETIME()), 126);
    EXEC master.sys.xp_delete_file 0, N'E:\SQLBackups\RetailDB\FULL\', N'bak', @cut, 0;

    SET @cut = CONVERT(NVARCHAR(19), DATEADD(DAY, -@DiffDays, SYSDATETIME()), 126);
    EXEC master.sys.xp_delete_file 0, N'E:\SQLBackups\RetailDB\DIFF\', N'bak', @cut, 0;

    SET @cut = CONVERT(NVARCHAR(19), DATEADD(DAY, -@LogDays, SYSDATETIME()), 126);
    EXEC master.sys.xp_delete_file 0, N'E:\SQLBackups\RetailDB\LOG\',  N'trn', @cut, 0;

    -- Keep msdb small: forget backup history older than 60 days
    SET @hist = DATEADD(DAY, -60, GETDATE());
    EXEC msdb.dbo.sp_delete_backuphistory @oldest_date = @hist;

    RAISERROR('   Cleanup done (FULL > %d days, DIFF > %d days, LOG > %d days removed).', 0, 1,
              @FullDays, @DiffDays, @LogDays) WITH NOWAIT;
END;
GO

/* =====================================================================
   2. Remove old versions of the jobs (so the script can be re-run)
   ===================================================================== */
USE msdb;
GO
SET NOCOUNT ON;

DECLARE @old SYSNAME;
DECLARE oldjobs CURSOR LOCAL FAST_FORWARD FOR
    SELECT name FROM msdb.dbo.sysjobs WHERE name LIKE N'RetailDB - %';
OPEN oldjobs;
FETCH NEXT FROM oldjobs INTO @old;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC msdb.dbo.sp_delete_job @job_name = @old, @delete_unused_schedule = 1;
    FETCH NEXT FROM oldjobs INTO @old;
END
CLOSE oldjobs;
DEALLOCATE oldjobs;
GO

/* =====================================================================
   3. Create the four jobs
      Schedule codes used below (sp_add_schedule):
        @freq_type 8 = weekly  -> @freq_interval = days bitmask
                                  (1 Sun, 2 Mon, 4 Tue, 8 Wed, 16 Thu, 32 Fri, 64 Sat)
        @freq_type 4 = daily   -> @freq_subday_type 4 = every N minutes
        @active_start_time is HHMMSS (10000 = 01:00:00)
   ===================================================================== */
DECLARE @sid INT;

/* ---------- FULL: Sunday 01:00 ---------- */
EXEC msdb.dbo.sp_add_job
     @job_name = N'RetailDB - FULL backup (weekly)',
     @description = N'Weekly full backup of RetailDB with CHECKSUM + COMPRESSION, then RESTORE VERIFYONLY.',
     @category_name = N'Database Maintenance',
     @owner_login_name = N'sa',
     @notify_level_eventlog = 2;                                   -- 2 = on failure
EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'RetailDB - FULL backup (weekly)',
     @step_name = N'Full backup + verify',
     @subsystem = N'TSQL', @database_name = N'master',
     @command = N'EXEC dbo.usp_BackupRetailDB @Type = ''FULL'';',
     @retry_attempts = 1, @retry_interval = 5;
EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'RetailDB - Sunday 01:00',
     @freq_type = 8, @freq_interval = 1, @freq_recurrence_factor = 1,
     @active_start_time = 10000,
     @schedule_id = @sid OUTPUT;
EXEC msdb.dbo.sp_attach_schedule @job_name = N'RetailDB - FULL backup (weekly)', @schedule_id = @sid;
EXEC msdb.dbo.sp_add_jobserver   @job_name = N'RetailDB - FULL backup (weekly)';

/* ---------- DIFF: Monday-Saturday 01:00 ---------- */
EXEC msdb.dbo.sp_add_job
     @job_name = N'RetailDB - DIFF backup (daily)',
     @description = N'Daily differential backup of RetailDB (Mon-Sat), then RESTORE VERIFYONLY.',
     @category_name = N'Database Maintenance',
     @owner_login_name = N'sa',
     @notify_level_eventlog = 2;
EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'RetailDB - DIFF backup (daily)',
     @step_name = N'Differential backup + verify',
     @subsystem = N'TSQL', @database_name = N'master',
     @command = N'EXEC dbo.usp_BackupRetailDB @Type = ''DIFF'';',
     @retry_attempts = 1, @retry_interval = 5;
EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'RetailDB - Mon-Sat 01:00',
     @freq_type = 8, @freq_interval = 126, @freq_recurrence_factor = 1,   -- 2+4+8+16+32+64
     @active_start_time = 10000,
     @schedule_id = @sid OUTPUT;
EXEC msdb.dbo.sp_attach_schedule @job_name = N'RetailDB - DIFF backup (daily)', @schedule_id = @sid;
EXEC msdb.dbo.sp_add_jobserver   @job_name = N'RetailDB - DIFF backup (daily)';

/* ---------- LOG: every 15 minutes ---------- */
EXEC msdb.dbo.sp_add_job
     @job_name = N'RetailDB - LOG backup (15 min)',
     @description = N'Transaction log backup of RetailDB every 15 minutes (RPO = 15 min), then RESTORE VERIFYONLY.',
     @category_name = N'Database Maintenance',
     @owner_login_name = N'sa',
     @notify_level_eventlog = 2;
EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'RetailDB - LOG backup (15 min)',
     @step_name = N'Log backup + verify',
     @subsystem = N'TSQL', @database_name = N'master',
     @command = N'EXEC dbo.usp_BackupRetailDB @Type = ''LOG'';',
     @retry_attempts = 1, @retry_interval = 1;
EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'RetailDB - every 15 minutes',
     @freq_type = 4, @freq_interval = 1,
     @freq_subday_type = 4, @freq_subday_interval = 15,
     @active_start_time = 0, @active_end_time = 235959,
     @schedule_id = @sid OUTPUT;
EXEC msdb.dbo.sp_attach_schedule @job_name = N'RetailDB - LOG backup (15 min)', @schedule_id = @sid;
EXEC msdb.dbo.sp_add_jobserver   @job_name = N'RetailDB - LOG backup (15 min)';

/* ---------- Cleanup: daily 02:00 ---------- */
EXEC msdb.dbo.sp_add_job
     @job_name = N'RetailDB - Cleanup old backups',
     @description = N'Retention policy: delete FULL backups older than 28 days, DIFF and LOG older than 14 days.',
     @category_name = N'Database Maintenance',
     @owner_login_name = N'sa',
     @notify_level_eventlog = 2;
EXEC msdb.dbo.sp_add_jobstep
     @job_name = N'RetailDB - Cleanup old backups',
     @step_name = N'Delete expired backup files',
     @subsystem = N'TSQL', @database_name = N'master',
     @command = N'EXEC dbo.usp_CleanupRetailDBBackups @FullDays = 28, @DiffDays = 14, @LogDays = 14;';
EXEC msdb.dbo.sp_add_schedule
     @schedule_name = N'RetailDB - daily 02:00',
     @freq_type = 4, @freq_interval = 1,
     @active_start_time = 20000,
     @schedule_id = @sid OUTPUT;
EXEC msdb.dbo.sp_attach_schedule @job_name = N'RetailDB - Cleanup old backups', @schedule_id = @sid;
EXEC msdb.dbo.sp_add_jobserver   @job_name = N'RetailDB - Cleanup old backups';
GO

/* =====================================================================
   4. Run each job once now (one at a time: two backups of the same
      database cannot run together), so the job history has entries.
   ===================================================================== */
DECLARE @job SYSNAME;
DECLARE runjobs CURSOR LOCAL FAST_FORWARD FOR
    SELECT name FROM (VALUES (1, N'RetailDB - FULL backup (weekly)'),
                             (2, N'RetailDB - DIFF backup (daily)'),
                             (3, N'RetailDB - LOG backup (15 min)'),
                             (4, N'RetailDB - Cleanup old backups')) AS v(seq, name)
    ORDER BY seq;
OPEN runjobs;
FETCH NEXT FROM runjobs INTO @job;
WHILE @@FETCH_STATUS = 0
BEGIN
    RAISERROR('Starting job: %s', 0, 1, @job) WITH NOWAIT;
    EXEC msdb.dbo.sp_start_job @job_name = @job;
    WAITFOR DELAY '00:00:03';

    -- wait until the job has finished
    WHILE EXISTS (SELECT 1
                  FROM   msdb.dbo.sysjobactivity AS ja
                  JOIN   msdb.dbo.sysjobs        AS j ON j.job_id = ja.job_id
                  WHERE  j.name = @job
                    AND  ja.session_id = (SELECT MAX(session_id) FROM msdb.dbo.syssessions)
                    AND  ja.start_execution_date IS NOT NULL
                    AND  ja.stop_execution_date  IS NULL)
        WAITFOR DELAY '00:00:02';

    FETCH NEXT FROM runjobs INTO @job;
END
CLOSE runjobs;
DEALLOCATE runjobs;
GO

/* =====================================================================
   5. Verification (screenshot these)
   ===================================================================== */

-- The jobs and when they run next
SELECT  j.name                                  AS JobName,
        CASE j.enabled WHEN 1 THEN 'Yes' ELSE 'No' END AS Enabled,
        s.name                                  AS ScheduleName,
        SUSER_SNAME(j.owner_sid)                AS JobOwner,
        CASE WHEN js.next_run_date > 0
             THEN msdb.dbo.agent_datetime(js.next_run_date, js.next_run_time) END AS NextRun
FROM    msdb.dbo.sysjobs         AS j
JOIN    msdb.dbo.sysjobschedules AS js ON js.job_id = j.job_id
JOIN    msdb.dbo.sysschedules    AS s  ON s.schedule_id = js.schedule_id
WHERE   j.name LIKE N'RetailDB - %'
ORDER BY j.name;

-- Job history (step 0 = overall job outcome)
SELECT  j.name                                                  AS JobName,
        h.step_id                                               AS Step,
        h.step_name                                             AS StepName,
        msdb.dbo.agent_datetime(h.run_date, h.run_time)         AS RunAt,
        CASE h.run_status WHEN 0 THEN 'Failed'   WHEN 1 THEN 'Succeeded'
                          WHEN 2 THEN 'Retry'    WHEN 3 THEN 'Canceled'
                          ELSE 'In progress' END                AS Status,
        STUFF(STUFF(RIGHT('000000' + CAST(h.run_duration AS VARCHAR(6)), 6), 5, 0, ':'), 3, 0, ':') AS Duration,
        LEFT(h.message, 250)                                    AS Message
FROM    msdb.dbo.sysjobhistory AS h
JOIN    msdb.dbo.sysjobs       AS j ON j.job_id = h.job_id
WHERE   j.name LIKE N'RetailDB - %'
ORDER BY RunAt DESC, h.step_id DESC;
GO
