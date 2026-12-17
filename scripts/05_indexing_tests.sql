/* =====================================================================
   05_indexing_tests.sql
   DAM Semester Project - Phase 4 (Rubric item 2: indexing + performance, 3 marks)

   What this script does (run the whole file with F5, ~3-8 minutes):
     A. Copies Orders, OrderDetails and Customers into a separate schema "perf"
        as HEAPS (no indexes at all). The real dbo tables are not touched.
     B. Runs 10 test queries + 1 write test WITHOUT indexes          -> Phase "1-NoIndex"
     C. Creates clustered and non-clustered (incl. covering) indexes
     D. Runs exactly the same tests again WITH indexes               -> Phase "2-Indexed"
     E. Prints a before/after comparison table (copy it into Excel for the chart)

   How each test is measured (perf.usp_RunTest):
     - CHECKPOINT + DBCC DROPCLEANBUFFERS before every run = "cold cache",
       so every run reads from disk the same way (fair comparison).
       !! Only ever do this on your own test machine, never on a production server.
     - Logical reads, physical reads and CPU time are taken from
       sys.dm_exec_requests before/after the query; elapsed time from SYSDATETIME().
     - Each test runs 3 times; the comparison uses the average.
     - Each query returns one number ("Answer") so we can prove the indexed
       and non-indexed versions return the same result.

   Re-runnable: it drops and rebuilds everything in the perf schema each time.
   ===================================================================== */

USE RetailDB;
GO
SET NOCOUNT ON;
GO

/* =====================================================================
   A. Setup: heap copies, results table, test-runner procedures
   ===================================================================== */
DROP PROCEDURE IF EXISTS perf.usp_RunAllTests;
DROP PROCEDURE IF EXISTS perf.usp_RunTest;
DROP TABLE IF EXISTS perf.Results;
DROP TABLE IF EXISTS perf.OrderDetails;
DROP TABLE IF EXISTS perf.Orders;
DROP TABLE IF EXISTS perf.Customers;
GO
IF SCHEMA_ID(N'perf') IS NULL
    EXEC (N'CREATE SCHEMA perf AUTHORIZATION dbo;');
GO

RAISERROR('A. Creating heap copies (no indexes)...', 0, 1) WITH NOWAIT;

/* SELECT ... INTO creates a brand-new table with NO indexes and NO constraints = a heap */
SELECT OrderID, CustomerID, EmployeeID, OrderDate, Status, ShipCity, TotalAmount
INTO   perf.Orders
FROM   dbo.Orders;

SELECT OrderDetailID, OrderID, ProductID, Quantity, UnitPrice, Discount, LineTotal
INTO   perf.OrderDetails
FROM   dbo.OrderDetails;

SELECT CustomerID, FirstName, LastName, Gender, Email, City
INTO   perf.Customers
FROM   dbo.Customers;
GO

/* Safety check: stop the whole script if the copies are missing or incomplete.
   SET NOEXEC ON makes SQL Server skip every following batch (until NOEXEC OFF at the end). */
/* Row counts come from sys.partitions, so this check works even if a copy was never created. */
IF EXISTS
(
    SELECT 1
    FROM   (VALUES (N'Orders'), (N'OrderDetails'), (N'Customers')) AS t(name)
    WHERE  OBJECT_ID(N'perf.' + t.name) IS NULL
       OR  (SELECT SUM(p.rows) FROM sys.partitions AS p
            WHERE p.object_id = OBJECT_ID(N'perf.' + t.name) AND p.index_id IN (0, 1))
           <>
           (SELECT SUM(p.rows) FROM sys.partitions AS p
            WHERE p.object_id = OBJECT_ID(N'dbo.'  + t.name) AND p.index_id IN (0, 1))
)
BEGIN
    RAISERROR('SETUP FAILED: the perf copies are missing or incomplete. Nothing else will run. Fix the error above, then re-run this script.', 16, 1);
    SET NOEXEC ON;
END
ELSE
    RAISERROR('   Setup OK: all three heap copies have the correct row counts.', 0, 1) WITH NOWAIT;
GO

CREATE TABLE perf.Results
(
    ResultID       INT IDENTITY(1,1) PRIMARY KEY,
    Phase          VARCHAR(20)    NOT NULL,
    TestCode       VARCHAR(10)    NOT NULL,
    Description    NVARCHAR(200)  NOT NULL,
    RunNo          INT            NOT NULL,
    ElapsedMs      DECIMAL(12,3)  NOT NULL,
    CpuMs          INT            NOT NULL,
    LogicalReads   BIGINT         NOT NULL,
    PhysicalReads  BIGINT         NOT NULL,
    Answer         DECIMAL(18,2)  NULL,
    RunAt          DATETIME2(0)   NOT NULL DEFAULT (SYSDATETIME())
);
GO

/* Runs one test query @Runs times (cold cache each time) and records the measurements */
CREATE OR ALTER PROCEDURE perf.usp_RunTest
    @Phase        VARCHAR(20),
    @TestCode     VARCHAR(10),
    @Description  NVARCHAR(200),
    @Sql          NVARCHAR(MAX),          -- must set @ans (the query's one-number answer)
    @Runs         INT = 3,
    @Cleanup      NVARCHAR(MAX) = NULL    -- optional, runs after each measurement (not timed)
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @i INT = 1, @t0 DATETIME2(7), @t1 DATETIME2(7), @ans DECIMAL(18,2),
            @lr0 BIGINT, @lr1 BIGINT, @pr0 BIGINT, @pr1 BIGINT, @cpu0 INT, @cpu1 INT;

    WHILE @i <= @Runs
    BEGIN
        CHECKPOINT;                                   -- write dirty pages to disk
        DBCC DROPCLEANBUFFERS WITH NO_INFOMSGS;       -- empty the data cache (cold start)

        SELECT @lr0 = logical_reads, @pr0 = reads, @cpu0 = cpu_time
        FROM   sys.dm_exec_requests WHERE session_id = @@SPID;
        SET @t0 = SYSDATETIME();

        EXEC sys.sp_executesql @Sql, N'@ans DECIMAL(18,2) OUTPUT', @ans = @ans OUTPUT;

        SET @t1 = SYSDATETIME();
        SELECT @lr1 = logical_reads, @pr1 = reads, @cpu1 = cpu_time
        FROM   sys.dm_exec_requests WHERE session_id = @@SPID;

        INSERT INTO perf.Results (Phase, TestCode, Description, RunNo, ElapsedMs, CpuMs, LogicalReads, PhysicalReads, Answer)
        VALUES (@Phase, @TestCode, @Description, @i,
                DATEDIFF(MICROSECOND, @t0, @t1) / 1000.0,
                @cpu1 - @cpu0, @lr1 - @lr0, @pr1 - @pr0, @ans);

        IF @Cleanup IS NOT NULL
            EXEC sys.sp_executesql @Cleanup;

        SET @i += 1;
    END
END;
GO

/* The full test suite. Defined once, so both phases run EXACTLY the same queries. */
CREATE OR ALTER PROCEDURE perf.usp_RunAllTests
    @Phase VARCHAR(20),
    @Runs  INT = 3
AS
BEGIN
    SET NOCOUNT ON;

    /* ---------- Queries expected to BENEFIT from indexes ---------- */
    RAISERROR('   [%s] Q1 point lookup', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'Q1', N'Point lookup: one order by OrderID (= 250000)',
         N'SELECT @ans = TotalAmount FROM perf.Orders WHERE OrderID = 250000;', @Runs;

    RAISERROR('   [%s] Q2 date range', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'Q2', N'Range: revenue for March 2024 (SARGable date range)',
         N'SELECT @ans = SUM(TotalAmount) FROM perf.Orders
           WHERE OrderDate >= ''2024-03-01'' AND OrderDate < ''2024-04-01'';', @Runs;

    RAISERROR('   [%s] Q3 join', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'Q3', N'Join: total of all order lines for customer 12345',
         N'SELECT @ans = SUM(od.LineTotal)
           FROM   perf.Orders AS o
           JOIN   perf.OrderDetails AS od ON od.OrderID = o.OrderID
           WHERE  o.CustomerID = 12345;', @Runs;

    RAISERROR('   [%s] Q4 group by', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'Q4', N'GROUP BY + ORDER BY: top 10 products by revenue',
         N'SELECT @ans = SUM(Revenue) FROM
             (SELECT TOP (10) SUM(LineTotal) AS Revenue
              FROM perf.OrderDetails GROUP BY ProductID ORDER BY Revenue DESC) AS t;', @Runs;

    RAISERROR('   [%s] Q5 top-N order by', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'Q5', N'TOP-N + ORDER BY: the 100 most recent orders',
         N'SELECT @ans = SUM(TotalAmount) FROM
             (SELECT TOP (100) TotalAmount FROM perf.Orders
              ORDER BY OrderDate DESC, OrderID DESC) AS t;', @Runs;

    /* ---------- Counter-examples: indexes help little or not at all ---------- */
    RAISERROR('   [%s] C1 non-SARGable', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'C1', N'Non-SARGable: same as Q2 but YEAR()/MONTH() on the column',
         N'SELECT @ans = SUM(TotalAmount) FROM perf.Orders
           WHERE YEAR(OrderDate) = 2024 AND MONTH(OrderDate) = 3;', @Runs;

    RAISERROR('   [%s] C2 LIKE prefix', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'C2', N'LIKE with prefix: LastName LIKE ''Kha%'' (can seek)',
         N'SELECT @ans = COUNT(*) FROM perf.Customers WHERE LastName LIKE N''Kha%'';', @Runs;

    RAISERROR('   [%s] C3 LIKE leading wildcard', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'C3', N'LIKE with leading wildcard: LastName LIKE ''%han'' (cannot seek)',
         N'SELECT @ans = COUNT(*) FROM perf.Customers WHERE LastName LIKE N''%han'';', @Runs;

    RAISERROR('   [%s] C4 low selectivity', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'C4', N'Low selectivity: Status = ''Delivered'' (~87% of rows)',
         N'SELECT @ans = SUM(TotalAmount) FROM perf.Orders WHERE Status = ''Delivered'';', @Runs;

    /* ---------- The cost of indexes: writes get slower ---------- */
    RAISERROR('   [%s] W1 insert 100,000 rows', 0, 1, @Phase) WITH NOWAIT;
    EXEC perf.usp_RunTest @Phase, 'W1', N'Write cost: INSERT 100,000 rows into OrderDetails',
         N'INSERT INTO perf.OrderDetails (OrderID, ProductID, Quantity, UnitPrice, Discount, LineTotal)
           SELECT TOP (100000) -OrderID, ProductID, Quantity, UnitPrice, Discount, LineTotal
           FROM dbo.OrderDetails;
           SET @ans = @@ROWCOUNT;', @Runs,
         N'DELETE FROM perf.OrderDetails WHERE OrderID < 0;';   -- remove the test rows (not timed)
END;
GO

/* Index inventory of the perf tables (used before and after indexing) */
CREATE OR ALTER VIEW perf.vIndexes
AS
SELECT  OBJECT_SCHEMA_NAME(i.object_id) + N'.' + OBJECT_NAME(i.object_id) AS TableName,
        ISNULL(i.name, N'(none - HEAP)')               AS IndexName,
        i.type_desc                                    AS IndexType,
        SUM(ps.row_count)                              AS TotalRows,
        CAST(SUM(ps.used_page_count) * 8 / 1024.0 AS DECIMAL(10,1)) AS SizeMB
FROM    sys.indexes AS i
JOIN    sys.dm_db_partition_stats AS ps
        ON ps.object_id = i.object_id AND ps.index_id = i.index_id
WHERE   OBJECT_SCHEMA_NAME(i.object_id) = N'perf'
  AND   OBJECT_NAME(i.object_id) IN (N'Orders', N'OrderDetails', N'Customers')
GROUP BY i.object_id, i.name, i.type_desc;
GO

-- Screenshot 1: the copies are heaps (no indexes)
SELECT * FROM perf.vIndexes ORDER BY TableName, IndexType;
GO

/* =====================================================================
   B. Phase 1: run all tests WITHOUT indexes
   ===================================================================== */
RAISERROR('B. Phase 1 - running tests WITHOUT indexes...', 0, 1) WITH NOWAIT;
EXEC perf.usp_RunAllTests @Phase = '1-NoIndex', @Runs = 3;
GO

/* =====================================================================
   C. Create the indexes
      Clustered indexes FIRST: creating a clustered index rebuilds the table,
      so creating it after the non-clustered ones would rebuild those too.
   ===================================================================== */
RAISERROR('C. Creating indexes...', 0, 1) WITH NOWAIT;

-- Clustered indexes (via primary keys): the table rows themselves are stored in key order
ALTER TABLE perf.Orders       ADD CONSTRAINT PK_perf_Orders       PRIMARY KEY CLUSTERED (OrderID);
ALTER TABLE perf.OrderDetails ADD CONSTRAINT PK_perf_OrderDetails PRIMARY KEY CLUSTERED (OrderDetailID);
ALTER TABLE perf.Customers    ADD CONSTRAINT PK_perf_Customers    PRIMARY KEY CLUSTERED (CustomerID);

-- Non-clustered indexes: separate B-trees that point back to the clustered key
CREATE NONCLUSTERED INDEX IX_perf_Orders_OrderDate      ON perf.Orders (OrderDate) INCLUDE (TotalAmount);   -- covering for Q2, Q5
CREATE NONCLUSTERED INDEX IX_perf_Orders_CustomerID     ON perf.Orders (CustomerID);                         -- Q3 (OrderID is in the leaf automatically)
CREATE NONCLUSTERED INDEX IX_perf_Orders_Status         ON perf.Orders (Status);                             -- C4 (expected to be ignored)
CREATE NONCLUSTERED INDEX IX_perf_OrderDetails_OrderID  ON perf.OrderDetails (OrderID)   INCLUDE (LineTotal); -- covering for Q3
CREATE NONCLUSTERED INDEX IX_perf_OrderDetails_ProductID ON perf.OrderDetails (ProductID) INCLUDE (LineTotal); -- covering for Q4
CREATE NONCLUSTERED INDEX IX_perf_Customers_LastName    ON perf.Customers (LastName);                        -- C2, C3
GO

-- Screenshot 2: the indexes that now exist, with their sizes
SELECT * FROM perf.vIndexes ORDER BY TableName, IndexType, IndexName;
GO

/* =====================================================================
   D. Phase 2: run exactly the same tests WITH indexes
   ===================================================================== */
RAISERROR('D. Phase 2 - running tests WITH indexes...', 0, 1) WITH NOWAIT;
EXEC perf.usp_RunAllTests @Phase = '2-Indexed', @Runs = 3;
GO

/* =====================================================================
   E. Results
   ===================================================================== */
RAISERROR('E. Done - see the Results tab.', 0, 1) WITH NOWAIT;

-- Screenshot 3 (the main one): before vs after, averages of 3 cold runs
WITH avgs AS
(
    SELECT  Phase, TestCode, MAX(Description) AS Description,
            AVG(ElapsedMs)              AS AvgMs,
            AVG(CAST(CpuMs AS DECIMAL(12,1))) AS AvgCpuMs,
            AVG(LogicalReads)           AS AvgReads,
            MAX(Answer)                 AS Answer
    FROM    perf.Results
    GROUP BY Phase, TestCode
)
SELECT  n.TestCode,
        n.Description,
        n.AvgReads                         AS Reads_NoIndex,
        x.AvgReads                         AS Reads_Indexed,
        CAST(n.AvgMs AS DECIMAL(10,1))     AS Ms_NoIndex,
        CAST(x.AvgMs AS DECIMAL(10,1))     AS Ms_Indexed,
        CAST(100.0 * (n.AvgReads - x.AvgReads) / NULLIF(n.AvgReads, 0) AS DECIMAL(7,1)) AS ReadsSavedPct,
        CAST(100.0 * (n.AvgMs    - x.AvgMs)    / NULLIF(n.AvgMs, 0)    AS DECIMAL(7,1)) AS TimeSavedPct,
        CASE WHEN n.Answer = x.Answer THEN 'Same' ELSE 'DIFFERENT' END AS SameAnswer
FROM    avgs AS n
JOIN    avgs AS x ON x.TestCode = n.TestCode
WHERE   n.Phase = '1-NoIndex'
  AND   x.Phase = '2-Indexed'
ORDER BY n.TestCode;

-- Every individual run (for the appendix)
SELECT Phase, TestCode, RunNo, ElapsedMs, CpuMs, LogicalReads, PhysicalReads, Answer
FROM   perf.Results
ORDER BY TestCode, Phase, RunNo;
GO

SET NOEXEC OFF;   -- re-enable execution (only matters if the setup check failed)
GO
