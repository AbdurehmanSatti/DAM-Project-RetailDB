/* =====================================================================
   05b_index_plan_demos.sql
   DAM Semester Project - Phase 4: execution-plan screenshots

   Run AFTER 05_indexing_tests.sql (it uses the indexed perf tables).

   HOW TO USE:
     1. Press Ctrl + M  (Include Actual Execution Plan) - turn it on once.
     2. Highlight ONE demo block at a time (from its comment line down to GO)
        and press F5.
     3. Screenshot three tabs for each demo:
          - Results        (the query answer)
          - Messages       (STATISTICS IO / TIME: logical reads + CPU/elapsed ms)
          - Execution plan (scan vs seek, key lookup, etc.)
        Hover over a plan operator to see "Actual Number of Rows", "Number of Reads", etc.
   ===================================================================== */

USE RetailDB;
GO
SET STATISTICS IO, TIME ON;   -- reads and timings appear in the Messages tab
GO

/* ---------------------------------------------------------------------
   Demo 1: Table/Clustered Index SCAN vs Clustered Index SEEK
   Same query twice. WITH (INDEX(0)) forces a full scan, i.e. how the
   query ran before the clustered index existed.
   Expect: query 1 reads thousands of pages, query 2 reads ~3 pages.
   --------------------------------------------------------------------- */
SELECT OrderID, OrderDate, Status, TotalAmount
FROM   perf.Orders WITH (INDEX(0))          -- forced full scan
WHERE  OrderID = 250000;

SELECT OrderID, OrderDate, Status, TotalAmount
FROM   perf.Orders                          -- optimizer picks Clustered Index Seek
WHERE  OrderID = 250000;
GO

/* ---------------------------------------------------------------------
   Demo 2: KEY LOOKUP vs COVERING index
   IX_perf_Orders_CustomerID only contains CustomerID (+ OrderID, the clustered key).
   Asking for OrderDate and TotalAmount forces a Key Lookup per row.
   --------------------------------------------------------------------- */
-- 2a: Index Seek + Key Lookup (look for the "Key Lookup (Clustered)" operator)
SELECT OrderID, OrderDate, TotalAmount
FROM   perf.Orders
WHERE  CustomerID = 12345;
GO

-- 2b: create a covering index that INCLUDEs the extra columns
CREATE NONCLUSTERED INDEX IX_perf_Orders_CustomerID_Covering
    ON perf.Orders (CustomerID) INCLUDE (OrderDate, TotalAmount);
GO

-- 2c: same query: now an Index Seek only, no Key Lookup, fewer reads
SELECT OrderID, OrderDate, TotalAmount
FROM   perf.Orders
WHERE  CustomerID = 12345;
GO

-- 2d: clean up so the main test results stay reproducible
DROP INDEX IX_perf_Orders_CustomerID_Covering ON perf.Orders;
GO

/* ---------------------------------------------------------------------
   Demo 3: SARGable vs non-SARGable predicate
   Both return the same answer. Wrapping the column in YEAR()/MONTH()
   hides it from the index, so SQL Server must scan every row.
   Expect: query 1 = Index Seek, query 2 = Index Scan.
   --------------------------------------------------------------------- */
SELECT COUNT(*) AS Orders, SUM(TotalAmount) AS Revenue
FROM   perf.Orders
WHERE  OrderDate >= '2024-03-01' AND OrderDate < '2024-04-01';   -- SARGable

SELECT COUNT(*) AS Orders, SUM(TotalAmount) AS Revenue
FROM   perf.Orders
WHERE  YEAR(OrderDate) = 2024 AND MONTH(OrderDate) = 3;          -- non-SARGable
GO

/* ---------------------------------------------------------------------
   Demo 4: low selectivity - the optimizer IGNORES an index
   ~87% of orders are 'Delivered'. Using IX_perf_Orders_Status would mean
   ~435,000 key lookups, so the optimizer scans the table instead.
   Query 2 forces the index to show WHY: far more logical reads.
   --------------------------------------------------------------------- */
SELECT SUM(TotalAmount) AS DeliveredRevenue
FROM   perf.Orders
WHERE  Status = 'Delivered';                                     -- optimizer: Clustered Index Scan

SELECT SUM(TotalAmount) AS DeliveredRevenue
FROM   perf.Orders WITH (INDEX(IX_perf_Orders_Status))           -- forced: Seek + ~435k Key Lookups
WHERE  Status = 'Delivered';
GO

/* ---------------------------------------------------------------------
   Demo 5: LIKE with a prefix vs a leading wildcard
   Same answer ('Khan' is the only match), different plans.
   Expect: query 1 = Index Seek, query 2 = Index Scan.
   --------------------------------------------------------------------- */
SELECT COUNT(*) AS Customers FROM perf.Customers WHERE LastName LIKE N'Kha%';
SELECT COUNT(*) AS Customers FROM perf.Customers WHERE LastName LIKE N'%han';
GO

SET STATISTICS IO, TIME OFF;
GO
