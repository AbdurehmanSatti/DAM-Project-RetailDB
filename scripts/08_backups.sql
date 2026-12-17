/* =====================================================================
   08_backups.sql
   DAM Semester Project - Phase 7, Step 1 (Rubric item 4b: backup creation)

   1. Creates master.dbo.usp_BackupRetailDB  - takes ONE backup (FULL / DIFF / LOG)
      with CHECKSUM + COMPRESSION and a clear file name, then verifies it with
      RESTORE VERIFYONLY. The Agent jobs (09) call this same procedure.
   2. Creates RetailDB.dbo.usp_SimulateSales - adds new orders, so there are real
      changes between backups (like a shop open for business).
   3. Takes a first backup chain by hand:
         FULL -> sales -> LOG -> sales -> LOG -> DIFF -> sales -> LOG
   4. Shows the backup history from msdb, including the LSN chain.

   File naming:  E:\SQLBackups\RetailDB\<TYPE>\RetailDB_<TYPE>_yyyyMMdd_HHmmss.<bak|trn>
   Run the whole file with F5 (~1-3 minutes). Watch the Messages tab.
   ===================================================================== */

/* =====================================================================
   1. Backup procedure (kept in master, so it still exists even if RetailDB is damaged)
   ===================================================================== */
USE master;
GO
CREATE OR ALTER PROCEDURE dbo.usp_BackupRetailDB
    @Type VARCHAR(4)                     -- 'FULL', 'DIFF' or 'LOG'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @root  NVARCHAR(200) = N'E:\SQLBackups\RetailDB\',
            @stamp NVARCHAR(20)  = FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmmss'),
            @file  NVARCHAR(400),
            @name  NVARCHAR(128),
            @msg   NVARCHAR(500);

    SET @Type = UPPER(@Type);
    IF @Type NOT IN ('FULL', 'DIFF', 'LOG')
    BEGIN
        RAISERROR('@Type must be FULL, DIFF or LOG.', 16, 1);
        RETURN 1;
    END;

    SET @file = @root + @Type + N'\RetailDB_' + @Type + N'_' + @stamp
              + CASE WHEN @Type = 'LOG' THEN N'.trn' ELSE N'.bak' END;
    SET @name = N'RetailDB ' + @Type + N' ' + @stamp;

    IF @Type = 'FULL'
        BACKUP DATABASE RetailDB TO DISK = @file
        WITH CHECKSUM, COMPRESSION, INIT, NAME = @name, STATS = 25;
    ELSE IF @Type = 'DIFF'
        BACKUP DATABASE RetailDB TO DISK = @file
        WITH DIFFERENTIAL, CHECKSUM, COMPRESSION, INIT, NAME = @name, STATS = 25;
    ELSE
        BACKUP LOG RetailDB TO DISK = @file
        WITH CHECKSUM, COMPRESSION, INIT, NAME = @name;

    IF @@ERROR <> 0 RETURN 1;            -- backup failed: stop (the error is already reported)

    /* Verify: the backup is complete, readable, and every page checksum is correct */
    RESTORE VERIFYONLY FROM DISK = @file WITH CHECKSUM;
    IF @@ERROR <> 0 RETURN 1;

    SET @msg = N'   OK (backed up + verified): ' + @file;
    RAISERROR(@msg, 0, 1) WITH NOWAIT;
    RETURN 0;
END;
GO

/* =====================================================================
   2. Sales simulator: N new orders dated today, 3 lines each, stock reduced
   ===================================================================== */
USE RetailDB;
GO
CREATE OR ALTER PROCEDURE dbo.usp_SimulateSales
    @Orders INT = 500
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @new TABLE (OrderID INT PRIMARY KEY);

    -- New orders for random customers, shipped to the customer's city
    INSERT INTO dbo.Orders (CustomerID, EmployeeID, OrderDate, Status, ShipCity)
    OUTPUT inserted.OrderID INTO @new
    SELECT TOP (@Orders)
           c.CustomerID,
           1 + ABS(CHECKSUM(NEWID()) % 50),
           CAST(SYSDATETIME() AS DATE),
           'Pending',
           c.City
    FROM   dbo.Customers AS c
    ORDER BY NEWID();

    -- 3 lines per order
    INSERT INTO dbo.OrderDetails (OrderID, ProductID, Quantity, UnitPrice, Discount)
    SELECT n.OrderID, p.ProductID, k.Qty, p.UnitPrice, 0
    FROM   @new AS n
    CROSS JOIN (VALUES (1, 1), (2, 2), (3, 1)) AS k(Line, Qty)
    JOIN   dbo.Products AS p ON p.ProductID = ((n.OrderID * 7 + k.Line * 263) % 2000) + 1;

    -- Order totals
    UPDATE o
    SET    TotalAmount = t.Total
    FROM   dbo.Orders AS o
    JOIN  (SELECT od.OrderID, SUM(od.LineTotal) AS Total
           FROM   dbo.OrderDetails AS od
           JOIN   @new AS n ON n.OrderID = od.OrderID
           GROUP BY od.OrderID) AS t
          ON t.OrderID = o.OrderID;

    -- Stock goes down for the products sold (the Phase 3 trigger audits this)
    UPDATE p
    SET    StockQty = StockQty - 1
    FROM   dbo.Products AS p
    WHERE  p.StockQty > 0
      AND  p.ProductID IN (SELECT ((n.OrderID * 7 + k.Line * 263) % 2000) + 1
                           FROM @new AS n CROSS JOIN (VALUES (1), (2), (3)) AS k(Line));

    DECLARE @msg NVARCHAR(100) = CONCAT(N'   Simulated ', (SELECT COUNT(*) FROM @new), N' new orders.');
    RAISERROR(@msg, 0, 1) WITH NOWAIT;
END;
GO

/* =====================================================================
   3. The first backup chain, taken by hand
   ===================================================================== */
USE master;
GO
SET NOCOUNT ON;

RAISERROR('--- 1. FULL backup (starts the backup chain) ---', 0, 1) WITH NOWAIT;
EXEC dbo.usp_BackupRetailDB @Type = 'FULL';
GO

RAISERROR('--- 2. Sales, then LOG backup ---', 0, 1) WITH NOWAIT;
EXEC RetailDB.dbo.usp_SimulateSales @Orders = 500;
EXEC dbo.usp_BackupRetailDB @Type = 'LOG';
GO

RAISERROR('--- 3. Sales, then LOG backup ---', 0, 1) WITH NOWAIT;
EXEC RetailDB.dbo.usp_SimulateSales @Orders = 500;
EXEC dbo.usp_BackupRetailDB @Type = 'LOG';
GO

RAISERROR('--- 4. DIFF backup (all changes since the FULL) ---', 0, 1) WITH NOWAIT;
EXEC dbo.usp_BackupRetailDB @Type = 'DIFF';
GO

RAISERROR('--- 5. Sales, then LOG backup ---', 0, 1) WITH NOWAIT;
EXEC RetailDB.dbo.usp_SimulateSales @Orders = 500;
EXEC dbo.usp_BackupRetailDB @Type = 'LOG';
GO

/* =====================================================================
   4. Verification (screenshot these)
   ===================================================================== */

-- Backup history from msdb. For log backups, each FirstLSN must equal the
-- previous log's LastLSN: that is what an unbroken log chain means.
SELECT  bs.backup_set_id                              AS BackupSetID,
        CASE bs.type WHEN 'D' THEN 'FULL' WHEN 'I' THEN 'DIFF' WHEN 'L' THEN 'LOG' END AS BackupType,
        bs.backup_start_date                          AS StartedAt,
        DATEDIFF(SECOND, bs.backup_start_date, bs.backup_finish_date) AS DurationSec,
        CAST(bs.backup_size            / 1048576.0 AS DECIMAL(10,2)) AS SizeMB,
        CAST(bs.compressed_backup_size / 1048576.0 AS DECIMAL(10,2)) AS CompressedMB,
        bs.has_backup_checksums                       AS HasChecksum,
        bs.first_lsn                                  AS FirstLSN,
        bs.last_lsn                                   AS LastLSN,
        CASE WHEN bs.type = 'L'
             THEN CASE WHEN LAG(bs.last_lsn) OVER (PARTITION BY bs.type ORDER BY bs.first_lsn) IS NULL
                       THEN 'first log of the chain'
                       WHEN LAG(bs.last_lsn) OVER (PARTITION BY bs.type ORDER BY bs.first_lsn) = bs.first_lsn
                       THEN 'unbroken'
                       ELSE 'GAP!' END
        END                                           AS LogChain,
        mf.physical_device_name                       AS BackupFile
FROM    msdb.dbo.backupset         AS bs
JOIN    msdb.dbo.backupmediafamily AS mf ON mf.media_set_id = bs.media_set_id
WHERE   bs.database_name = N'RetailDB'
ORDER BY bs.backup_start_date, bs.backup_set_id;

-- The backup files on disk (depth 2, include files)
EXEC master.sys.xp_dirtree N'E:\SQLBackups\RetailDB', 2, 1;
GO
