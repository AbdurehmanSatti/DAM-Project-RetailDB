/* =====================================================================
   06_partitioning.sql
   DAM Semester Project - Phase 5 (Rubric item 3: partitioning, 3 marks)

   CONCEPT
     Table partitioning splits ONE logical table into several physical pieces
     (partitions) by the value of one column, here OrderDate by year.
     Queries and users still see a single table, but SQL Server can:
       - skip partitions that cannot contain matching rows (partition elimination)
       - move a whole year in or out instantly (SWITCH, metadata only)
       - place each year on its own filegroup/file (storage tiering, piecemeal backup)
       - maintain (rebuild, compress) one partition instead of the whole table

   DATASET
     dbo.SalesHistory is a sales "fact" table: one row per order line
     (2,000,004 rows, 2021-2025) built from Orders + OrderDetails + Products.
     Two identical copies are built:
       dbo.SalesHistory_NP  - NOT partitioned (baseline)
       dbo.SalesHistory     - partitioned by year
     Both have the SAME clustered key (SaleID, OrderDate) and the SAME
     non-clustered index, so the ONLY difference is partitioning.

   DESIGN
     Partition function : pf_SalesYear, RANGE RIGHT on DATE, yearly boundaries
                          2021-01-01 ... 2026-01-01  (6 boundaries -> 7 partitions)
     Partition scheme   : ps_SalesYear, one filegroup per year
         P1  < 2021        [PRIMARY]   always EMPTY (left end)
         P2  2021          FG_2021
         P3  2022          FG_2022
         P4  2023          FG_2023
         P5  2024          FG_2024
         P6  2025          FG_2025
         P7  >= 2026       FG_2026     EMPTY (right end, ready for new data)
     FG_2027 is created now and used later by SPLIT (06b).
     Empty partitions at both ends mean SPLIT and MERGE never have to move data.

   Run the whole file with F5 (~3-6 minutes). Re-running rebuilds everything.
   Then run 06b_partition_maintenance.sql for SWITCH / MERGE / SPLIT.
   ===================================================================== */

USE RetailDB;
GO
SET NOCOUNT ON;
GO

/* =====================================================================
   0. Clean up from a previous run (filegroups and files are kept)
   ===================================================================== */
DROP TABLE IF EXISTS dbo.SalesArchive2021;
DROP TABLE IF EXISTS dbo.SalesHistory;
DROP TABLE IF EXISTS dbo.SalesHistory_NP;
IF EXISTS (SELECT 1 FROM sys.partition_schemes   WHERE name = N'ps_SalesYear') DROP PARTITION SCHEME   ps_SalesYear;
IF EXISTS (SELECT 1 FROM sys.partition_functions WHERE name = N'pf_SalesYear') DROP PARTITION FUNCTION pf_SalesYear;
DROP PROCEDURE IF EXISTS part.usp_RunTest;
DROP TABLE IF EXISTS part.Results;
GO
IF SCHEMA_ID(N'part') IS NULL
    EXEC (N'CREATE SCHEMA part AUTHORIZATION dbo;');
GO

/* =====================================================================
   A. Filegroups and files: one per year (2021-2027), on drive E:
      Equivalent to, for each year:
        ALTER DATABASE RetailDB ADD FILEGROUP FG_2021;
        ALTER DATABASE RetailDB ADD FILE (NAME = RetailDB_FG2021,
            FILENAME = 'E:\...\RetailDB_FG2021.ndf', SIZE = 64MB, FILEGROWTH = 64MB)
            TO FILEGROUP FG_2021;
   ===================================================================== */
RAISERROR('A. Creating filegroups and files...', 0, 1) WITH NOWAIT;

DECLARE @y INT = 2021, @fg SYSNAME, @sql NVARCHAR(MAX),
        @path NVARCHAR(260) = N'E:\SQLServer\MSSQL17.MSSQLSERVER\MSSQL\DATA\';

WHILE @y <= 2027
BEGIN
    SET @fg = CONCAT(N'FG_', @y);

    IF NOT EXISTS (SELECT 1 FROM sys.filegroups WHERE name = @fg)
    BEGIN
        SET @sql = CONCAT(N'ALTER DATABASE RetailDB ADD FILEGROUP ', QUOTENAME(@fg), N';');
        PRINT @sql;
        EXEC (@sql);
    END

    IF NOT EXISTS (SELECT 1 FROM sys.database_files WHERE name = CONCAT(N'RetailDB_FG', @y))
    BEGIN
        SET @sql = CONCAT(N'ALTER DATABASE RetailDB ADD FILE (NAME = RetailDB_FG', @y,
                          N', FILENAME = ''', @path, N'RetailDB_FG', @y, N'.ndf''',
                          N', SIZE = 64MB, FILEGROWTH = 64MB) TO FILEGROUP ', QUOTENAME(@fg), N';');
        PRINT @sql;
        EXEC (@sql);
    END

    SET @y += 1;
END
GO

/* =====================================================================
   B. Partition function + partition scheme
   ===================================================================== */
RAISERROR('B. Creating partition function and scheme...', 0, 1) WITH NOWAIT;

/* RANGE RIGHT: each boundary value belongs to the partition on its RIGHT,
   so '2022-01-01' is the first day of the 2022 partition (natural for dates). */
CREATE PARTITION FUNCTION pf_SalesYear (DATE)
AS RANGE RIGHT FOR VALUES ('2021-01-01', '2022-01-01', '2023-01-01',
                           '2024-01-01', '2025-01-01', '2026-01-01');
GO

/* 6 boundaries = 7 partitions, so 7 filegroups (in order) */
CREATE PARTITION SCHEME ps_SalesYear
AS PARTITION pf_SalesYear
TO ([PRIMARY], FG_2021, FG_2022, FG_2023, FG_2024, FG_2025, FG_2026);
GO

/* =====================================================================
   C. The two tables: identical except for partitioning
   ===================================================================== */
RAISERROR('C. Creating and loading the two tables (2,000,004 rows each)...', 0, 1) WITH NOWAIT;

-- C1. Baseline: NOT partitioned (everything in PRIMARY)
CREATE TABLE dbo.SalesHistory_NP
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
    CONSTRAINT PK_SalesHistory_NP PRIMARY KEY CLUSTERED (SaleID, OrderDate)
) ON [PRIMARY];

-- C2. Partitioned: the table is created ON the partition scheme, by OrderDate.
--     A unique/clustered index on a partitioned table must contain the
--     partitioning column, which is why the key is (SaleID, OrderDate).
CREATE TABLE dbo.SalesHistory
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
    CONSTRAINT PK_SalesHistory PRIMARY KEY CLUSTERED (SaleID, OrderDate)
) ON ps_SalesYear (OrderDate);
GO

-- Load both tables with the same rows
INSERT INTO dbo.SalesHistory_NP WITH (TABLOCK)
       (SaleID, OrderID, OrderDate, CustomerID, ProductID, CategoryID, ShipCity, Quantity, UnitPrice, Discount, LineTotal)
SELECT od.OrderDetailID, o.OrderID, o.OrderDate, o.CustomerID, od.ProductID, p.CategoryID,
       o.ShipCity, od.Quantity, od.UnitPrice, od.Discount, od.LineTotal
FROM   dbo.OrderDetails AS od
JOIN   dbo.Orders       AS o ON o.OrderID   = od.OrderID
JOIN   dbo.Products     AS p ON p.ProductID = od.ProductID;

RAISERROR('   SalesHistory_NP loaded.', 0, 1) WITH NOWAIT;

INSERT INTO dbo.SalesHistory WITH (TABLOCK)
       (SaleID, OrderID, OrderDate, CustomerID, ProductID, CategoryID, ShipCity, Quantity, UnitPrice, Discount, LineTotal)
SELECT SaleID, OrderID, OrderDate, CustomerID, ProductID, CategoryID, ShipCity, Quantity, UnitPrice, Discount, LineTotal
FROM   dbo.SalesHistory_NP;

RAISERROR('   SalesHistory (partitioned) loaded.', 0, 1) WITH NOWAIT;
GO

-- Same non-clustered index on both. On the partitioned table it is ALIGNED
-- (built on the same partition scheme), which SWITCH requires.
CREATE NONCLUSTERED INDEX IX_SalesHistory_NP_ProductID
    ON dbo.SalesHistory_NP (ProductID) INCLUDE (LineTotal) ON [PRIMARY];

CREATE NONCLUSTERED INDEX IX_SalesHistory_ProductID
    ON dbo.SalesHistory (ProductID) INCLUDE (LineTotal) ON ps_SalesYear (OrderDate);
GO

/* =====================================================================
   D. Verification: how the rows are spread across partitions
   ===================================================================== */

-- Reusable view: partition number, filegroup, date range and row count
CREATE OR ALTER VIEW part.vPartitions
AS
SELECT  OBJECT_NAME(p.object_id)        AS TableName,
        p.partition_number              AS PartitionNo,
        fg.name                         AS FileGroupName,
        CAST(lo.value AS DATE)          AS FromDate_Inclusive,
        CAST(hi.value AS DATE)          AS ToDate_Exclusive,
        p.rows                          AS TotalRows
FROM    sys.partitions               AS p
JOIN    sys.indexes                  AS i   ON i.object_id = p.object_id AND i.index_id = p.index_id
JOIN    sys.partition_schemes        AS ps  ON ps.data_space_id = i.data_space_id
JOIN    sys.destination_data_spaces  AS dds ON dds.partition_scheme_id = ps.data_space_id
                                           AND dds.destination_id      = p.partition_number
JOIN    sys.filegroups               AS fg  ON fg.data_space_id = dds.data_space_id
LEFT JOIN sys.partition_range_values AS lo  ON lo.function_id = ps.function_id AND lo.boundary_id = p.partition_number - 1
LEFT JOIN sys.partition_range_values AS hi  ON hi.function_id = ps.function_id AND hi.boundary_id = p.partition_number
WHERE   p.index_id = 1;          -- the clustered index = the table data
GO

-- Screenshot 1: partitions, filegroups, date ranges, rows
SELECT * FROM part.vPartitions WHERE TableName = N'SalesHistory' ORDER BY PartitionNo;

-- Screenshot 2: the same thing computed with the $PARTITION function
SELECT   $PARTITION.pf_SalesYear(OrderDate) AS PartitionNo,
         MIN(OrderDate)                     AS FirstDate,
         MAX(OrderDate)                     AS LastDate,
         COUNT(*)                           AS TotalRows
FROM     dbo.SalesHistory
GROUP BY $PARTITION.pf_SalesYear(OrderDate)
ORDER BY PartitionNo;

-- Screenshot 3: the files behind the filegroups
SELECT  fg.name AS FileGroupName, df.name AS LogicalFile, df.physical_name AS PhysicalFile,
        df.size * 8 / 1024 AS SizeMB
FROM    sys.database_files AS df
JOIN    sys.filegroups     AS fg ON fg.data_space_id = df.data_space_id
ORDER BY fg.name;
GO

/* =====================================================================
   E. Performance: non-partitioned vs partitioned
      Same measuring method as Phase 4 (cold cache, 3 runs, reads + time).
   ===================================================================== */
CREATE TABLE part.Results
(
    ResultID       INT IDENTITY(1,1) PRIMARY KEY,
    TableVersion   VARCHAR(20)    NOT NULL,
    TestCode       VARCHAR(10)    NOT NULL,
    Description    NVARCHAR(200)  NOT NULL,
    RunNo          INT            NOT NULL,
    ElapsedMs      DECIMAL(12,3)  NOT NULL,
    CpuMs          INT            NOT NULL,
    LogicalReads   BIGINT         NOT NULL,
    PhysicalReads  BIGINT         NOT NULL,
    Answer         DECIMAL(18,2)  NULL
);
GO

CREATE OR ALTER PROCEDURE part.usp_RunTest
    @TableVersion VARCHAR(20),
    @TestCode     VARCHAR(10),
    @Description  NVARCHAR(200),
    @Sql          NVARCHAR(MAX),    -- must set @ans
    @Runs         INT = 3
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @i INT = 1, @t0 DATETIME2(7), @t1 DATETIME2(7), @ans DECIMAL(18,2),
            @lr0 BIGINT, @lr1 BIGINT, @pr0 BIGINT, @pr1 BIGINT, @cpu0 INT, @cpu1 INT;

    WHILE @i <= @Runs
    BEGIN
        CHECKPOINT;
        DBCC DROPCLEANBUFFERS WITH NO_INFOMSGS;      -- cold cache (test machine only!)

        SELECT @lr0 = logical_reads, @pr0 = reads, @cpu0 = cpu_time
        FROM   sys.dm_exec_requests WHERE session_id = @@SPID;
        SET @t0 = SYSDATETIME();

        EXEC sys.sp_executesql @Sql, N'@ans DECIMAL(18,2) OUTPUT', @ans = @ans OUTPUT;

        SET @t1 = SYSDATETIME();
        SELECT @lr1 = logical_reads, @pr1 = reads, @cpu1 = cpu_time
        FROM   sys.dm_exec_requests WHERE session_id = @@SPID;

        INSERT INTO part.Results (TableVersion, TestCode, Description, RunNo, ElapsedMs, CpuMs, LogicalReads, PhysicalReads, Answer)
        VALUES (@TableVersion, @TestCode, @Description, @i,
                DATEDIFF(MICROSECOND, @t0, @t1) / 1000.0,
                @cpu1 - @cpu0, @lr1 - @lr0, @pr1 - @pr0, @ans);
        SET @i += 1;
    END
END;
GO

RAISERROR('E. Running performance tests (both tables)...', 0, 1) WITH NOWAIT;

DECLARE @t TABLE (Version VARCHAR(20), TableName SYSNAME);
INSERT INTO @t VALUES ('1-NotPartitioned', N'dbo.SalesHistory_NP'), ('2-Partitioned', N'dbo.SalesHistory');

DECLARE @v VARCHAR(20), @tbl SYSNAME, @q NVARCHAR(MAX);
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT Version, TableName FROM @t ORDER BY Version;
OPEN c;
FETCH NEXT FROM c INTO @v, @tbl;
WHILE @@FETCH_STATUS = 0
BEGIN
    RAISERROR('   [%s] P1..P5', 0, 1, @v) WITH NOWAIT;

    -- P1: one year -> only 1 of 7 partitions needed
    SET @q = N'SELECT @ans = SUM(LineTotal) FROM ' + @tbl + N'
               WHERE OrderDate >= ''2024-01-01'' AND OrderDate < ''2025-01-01'';';
    EXEC part.usp_RunTest @v, 'P1', N'One year: total revenue for 2024', @q;

    -- P2: one month + one category -> still only 1 partition
    SET @q = N'SELECT @ans = SUM(LineTotal) FROM ' + @tbl + N'
               WHERE OrderDate >= ''2025-03-01'' AND OrderDate < ''2025-04-01'' AND CategoryID = 7;';
    EXEC part.usp_RunTest @v, 'P2', N'One month + category: Electronics revenue, March 2025', @q;

    -- P3: two years -> 2 of 7 partitions
    SET @q = N'SELECT @ans = COUNT(*) FROM ' + @tbl + N'
               WHERE OrderDate >= ''2023-01-01'' AND OrderDate < ''2025-01-01'';';
    EXEC part.usp_RunTest @v, 'P3', N'Two years: order lines in 2023-2024', @q;

    -- P4: no date filter -> no elimination possible, all partitions read
    SET @q = N'SELECT @ans = SUM(LineTotal) FROM ' + @tbl + N' WHERE ShipCity = N''Lahore'';';
    EXEC part.usp_RunTest @v, 'P4', N'No date filter: all-time revenue for Lahore', @q;

    -- P5: lookup on the non-clustered index (not the partition key)
    SET @q = N'SELECT @ans = SUM(LineTotal) FROM ' + @tbl + N' WHERE ProductID = 1234;';
    EXEC part.usp_RunTest @v, 'P5', N'Index lookup on ProductID (not the partition key)', @q;

    FETCH NEXT FROM c INTO @v, @tbl;
END
CLOSE c;
DEALLOCATE c;
GO

/* =====================================================================
   F. Results (screenshot this table; copy it into Excel for the chart)
   ===================================================================== */
RAISERROR('F. Done - see the Results tab.', 0, 1) WITH NOWAIT;

WITH s AS (
    SELECT TableVersion, TestCode, MAX(Description) AS Description,
           AVG(LogicalReads) AS Reads, MIN(ElapsedMs) AS BestMs, MAX(Answer) AS Answer
    FROM   part.Results
    GROUP BY TableVersion, TestCode),
m AS (
    SELECT DISTINCT TableVersion, TestCode,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY ElapsedMs)
               OVER (PARTITION BY TableVersion, TestCode) AS MedianMs
    FROM   part.Results)
SELECT  n.TestCode,
        n.Description,
        n.Reads                              AS Reads_NotPartitioned,
        x.Reads                              AS Reads_Partitioned,
        CAST(100.0 * (n.Reads - x.Reads) / NULLIF(n.Reads, 0) AS DECIMAL(7,1)) AS ReadsSavedPct,
        CAST(mn.MedianMs AS DECIMAL(10,1))   AS MedianMs_NotPartitioned,
        CAST(mx.MedianMs AS DECIMAL(10,1))   AS MedianMs_Partitioned,
        CAST(100.0 * (mn.MedianMs - mx.MedianMs) / NULLIF(mn.MedianMs, 0) AS DECIMAL(7,1)) AS TimeSavedPct,
        CASE WHEN n.Answer = x.Answer THEN 'Same' ELSE 'DIFFERENT' END AS SameAnswer
FROM    s AS n
JOIN    s AS x  ON x.TestCode = n.TestCode
JOIN    m AS mn ON mn.TestCode = n.TestCode AND mn.TableVersion = n.TableVersion
JOIN    m AS mx ON mx.TestCode = x.TestCode AND mx.TableVersion = x.TableVersion
WHERE   n.TableVersion = '1-NotPartitioned'
  AND   x.TableVersion = '2-Partitioned'
ORDER BY n.TestCode;
GO
