/* =====================================================================
   01_create_db.sql
   DAM Semester Project - Phase 2, Step 1
   Creates the RetailDB database on drive E:.

   Safe to re-run: if RetailDB already exists, nothing is changed.
   ===================================================================== */

USE master;
GO

IF DB_ID(N'RetailDB') IS NOT NULL
BEGIN
    PRINT 'RetailDB already exists - nothing was changed.';
    PRINT 'To rebuild from scratch, drop it first (Object Explorer > Databases > right-click RetailDB > Delete).';
END
ELSE
BEGIN
    CREATE DATABASE RetailDB
    ON PRIMARY
    (
        NAME       = RetailDB_Data,
        FILENAME   = 'E:\SQLServer\MSSQL17.MSSQLSERVER\MSSQL\DATA\RetailDB.mdf',
        SIZE       = 512MB,      -- pre-sized so the bulk data load doesn't grow the file repeatedly
        FILEGROWTH = 256MB       -- fixed-size growth (better than % growth on large files)
    )
    LOG ON
    (
        NAME       = RetailDB_Log,
        FILENAME   = 'E:\SQLServer\MSSQL17.MSSQLSERVER\MSSQL\DATA\RetailDB_log.ldf',
        SIZE       = 256MB,
        FILEGROWTH = 128MB
    );

    /* SIMPLE recovery while we bulk-load ~2.5 million rows: the log is reused
       after each checkpoint, so the .ldf stays small.
       In Phase 6 we switch to FULL recovery, which is required for
       transaction log backups and point-in-time restore. */
    EXEC (N'ALTER DATABASE RetailDB SET RECOVERY SIMPLE;');

    PRINT 'RetailDB created.';
END
GO

/* ---------- Verification (screenshot this) ---------- */
SELECT  name                 AS DatabaseName,
        recovery_model_desc  AS RecoveryModel,
        compatibility_level  AS CompatLevel,
        create_date          AS CreatedOn
FROM    sys.databases
WHERE   name = N'RetailDB';

SELECT  name                 AS LogicalName,
        type_desc            AS FileType,
        physical_name        AS PhysicalPath,
        size * 8 / 1024      AS SizeMB,
        growth * 8 / 1024    AS GrowthMB
FROM    RetailDB.sys.database_files;
GO
