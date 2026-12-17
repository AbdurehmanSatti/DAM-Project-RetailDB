/* =====================================================================
   06b_partition_maintenance.sql
   DAM Semester Project - Phase 5: partition management (SWITCH, MERGE, SPLIT)
   and the execution-plan proof of partition elimination.

   Run AFTER 06_partitioning.sql. Run it top to bottom ONCE.
   (To repeat it, run 06_partitioning.sql again first: it resets everything.)

   This is the classic "sliding window" used in real systems every year:
     1. SWITCH OUT the oldest year to an archive table  (instant)
     2. MERGE away the now-empty oldest partition       (instant)
     3. SPLIT a new empty partition for the coming year (instant)
   ===================================================================== */

USE RetailDB;
GO
SET NOCOUNT ON;
GO

/* =====================================================================
   PART 1 - Partition elimination in the execution plan
   Press Ctrl + M first (Include Actual Execution Plan), then run this
   block on its own (highlight from here to the first GO, then F5).
   In the plan, click the Scan operator (it may be the clustered index or the
   narrower ProductID index - both are aligned), press F4 and look at
   "Actual Partition Count" and "Actual Partitions Accessed".
   ===================================================================== */
SET STATISTICS IO ON;

SELECT SUM(LineTotal) AS Revenue2024_NotPartitioned
FROM   dbo.SalesHistory_NP
WHERE  OrderDate >= '2024-01-01' AND OrderDate < '2025-01-01';    -- scans all 2,000,004 rows

SELECT SUM(LineTotal) AS Revenue2024_Partitioned
FROM   dbo.SalesHistory
WHERE  OrderDate >= '2024-01-01' AND OrderDate < '2025-01-01';    -- Actual Partition Count = 1 (partition 5)

SET STATISTICS IO OFF;
GO

/* =====================================================================
   PART 2 - Starting point
   ===================================================================== */
PRINT '--- Before: 7 partitions, 2021-2025 hold data, both ends empty ---';
SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;
GO

/* =====================================================================
   PART 3 - Archive the year 2021
     A) the slow way : DELETE 2021 from the NON-partitioned table
     B) the fast way : SWITCH partition 2 (2021) out of the partitioned table
   Both are measured for time and transaction log usage.
   ===================================================================== */
PRINT '--- Archiving 2021: DELETE vs SWITCH ---';

-- The archive table must match the partitioned table exactly (columns,
-- clustered key, indexes) and live on the SAME filegroup as partition 2 (FG_2021).
CREATE TABLE dbo.SalesArchive2021
(
    SaleID      BIGINT         NOT NULL,
    OrderID     INT            NOT NULL,
    OrderDate   DATE           NOT NULL,
    CustomerID  INT            NOT NULL,
    ProductID   INT            NOT NULL,
    CategoryID  INT            NOT NULL,
    ShipCity    NVARCHAR(50)   NOT NULL,
    Quantity    INT            NOT NULL,
    UnitPrice   DECIMAL(10,2)  NOT NULL,
    Discount    DECIMAL(4,2)   NOT NULL,
    LineTotal   DECIMAL(12,2)  NOT NULL,
    CONSTRAINT PK_SalesArchive2021 PRIMARY KEY CLUSTERED (SaleID, OrderDate)
) ON FG_2021;

CREATE NONCLUSTERED INDEX IX_SalesArchive2021_ProductID
    ON dbo.SalesArchive2021 (ProductID) INCLUDE (LineTotal) ON FG_2021;
GO

DECLARE @t0 DATETIME2(7), @ms DECIMAL(12,3), @rows BIGINT, @logBytes BIGINT;
DECLARE @cmp TABLE (Method VARCHAR(60), RowsMoved BIGINT, ElapsedMs DECIMAL(12,3), LogMB DECIMAL(12,2));

-- A) DELETE (non-partitioned): every row is deleted and logged individually
BEGIN TRANSACTION;
    SET @t0 = SYSDATETIME();
    DELETE FROM dbo.SalesHistory_NP WHERE OrderDate < '2022-01-01';
    SET @rows = @@ROWCOUNT;
    SET @ms = DATEDIFF(MICROSECOND, @t0, SYSDATETIME()) / 1000.0;
    SELECT @logBytes = database_transaction_log_bytes_used
    FROM   sys.dm_tran_database_transactions
    WHERE  transaction_id = CURRENT_TRANSACTION_ID() AND database_id = DB_ID();
COMMIT;
INSERT INTO @cmp VALUES ('A) DELETE 2021 from non-partitioned table', @rows, @ms, @logBytes / 1048576.0);

-- B) SWITCH (partitioned): only metadata changes, no rows are copied
SET @rows = (SELECT rows FROM sys.partitions
             WHERE object_id = OBJECT_ID(N'dbo.SalesHistory') AND index_id = 1 AND partition_number = 2);
BEGIN TRANSACTION;
    SET @t0 = SYSDATETIME();
    ALTER TABLE dbo.SalesHistory SWITCH PARTITION 2 TO dbo.SalesArchive2021;
    SET @ms = DATEDIFF(MICROSECOND, @t0, SYSDATETIME()) / 1000.0;
    SELECT @logBytes = database_transaction_log_bytes_used
    FROM   sys.dm_tran_database_transactions
    WHERE  transaction_id = CURRENT_TRANSACTION_ID() AND database_id = DB_ID();
COMMIT;
INSERT INTO @cmp VALUES ('B) SWITCH partition 2 (2021) to archive table', @rows, @ms, @logBytes / 1048576.0);

-- Screenshot: DELETE vs SWITCH
SELECT * FROM @cmp;

-- Screenshot: partition 2 is now empty; the archive table holds 2021
SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;

SELECT N'SalesArchive2021' AS TableName, fg.name AS FileGroupName,
       MIN(a.OrderDate) AS FirstDate, MAX(a.OrderDate) AS LastDate, COUNT(*) AS TotalRows
FROM   dbo.SalesArchive2021 AS a
CROSS JOIN (SELECT ds.name
            FROM sys.indexes AS i
            JOIN sys.data_spaces AS ds ON ds.data_space_id = i.data_space_id
            WHERE i.object_id = OBJECT_ID(N'dbo.SalesArchive2021') AND i.index_id = 1) AS fg
GROUP BY fg.name;
GO

/* =====================================================================
   PART 4 - MERGE: remove the boundary '2021-01-01'
   Partitions 1 (< 2021) and 2 (2021) are both empty now, so merging them
   moves no data. FG_2021 leaves the partition scheme (it still holds the archive).
   ===================================================================== */
PRINT '--- MERGE RANGE (2021-01-01) ---';

DECLARE @t0 DATETIME2(7) = SYSDATETIME();
ALTER PARTITION FUNCTION pf_SalesYear() MERGE RANGE ('2021-01-01');
SELECT 'MERGE RANGE (2021-01-01)' AS Operation,
       DATEDIFF(MICROSECOND, @t0, SYSDATETIME()) / 1000.0 AS ElapsedMs;

-- Screenshot: 6 partitions now; partition 1 = everything before 2022 (empty)
SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;
GO

/* =====================================================================
   PART 5 - SPLIT: add a partition for 2027
   1) tell the scheme which filegroup the NEW partition will use (NEXT USED)
   2) split the empty last partition at '2027-01-01' (no data moves)
   ===================================================================== */
PRINT '--- SPLIT RANGE (2027-01-01) ---';

ALTER PARTITION SCHEME ps_SalesYear NEXT USED FG_2027;

DECLARE @t0 DATETIME2(7) = SYSDATETIME();
ALTER PARTITION FUNCTION pf_SalesYear() SPLIT RANGE ('2027-01-01');
SELECT 'SPLIT RANGE (2027-01-01)' AS Operation,
       DATEDIFF(MICROSECOND, @t0, SYSDATETIME()) / 1000.0 AS ElapsedMs;

-- Screenshot: 7 partitions again; 2026 on FG_2026, 2027+ on FG_2027
SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;
GO

/* =====================================================================
   PART 6 - New rows go to the right partition automatically
   ===================================================================== */
PRINT '--- Routing test: rows for 2026 and 2027 ---';

INSERT INTO dbo.SalesHistory (SaleID, OrderID, OrderDate, CustomerID, ProductID, CategoryID, ShipCity, Quantity, UnitPrice, Discount, LineTotal)
VALUES (-1, -1, '2026-06-15', 1, 1, 1, N'Islamabad', 1, 100.00, 0, 100.00),
       (-2, -2, '2027-02-01', 1, 1, 1, N'Lahore',    1, 200.00, 0, 200.00);

SELECT SaleID, OrderDate, $PARTITION.pf_SalesYear(OrderDate) AS LandedInPartition
FROM   dbo.SalesHistory
WHERE  SaleID < 0;

SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;

-- Remove the two test rows
DELETE FROM dbo.SalesHistory WHERE SaleID < 0;
GO
