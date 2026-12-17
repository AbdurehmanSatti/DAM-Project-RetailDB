/* =====================================================================
   04b_trigger_tests.sql
   DAM Semester Project - Phase 3: testing the audit trigger

   Run the whole file with F5. Each test is its own batch and returns its own
   result grids. Screenshot the grids of each test for the report.

     Test 1  single-row INSERT            -> 1 'INSERT' audit row
     Test 2  multi-row INSERT (3 rows)    -> 3 'INSERT' audit rows
     Test 3  multi-row UPDATE (Snacks)    -> 1 'UPDATE' audit row per product
     Test 4  multi-row DELETE (4 rows)    -> 4 'DELETE' audit rows
     Test 5  DELETE blocked by a FK       -> error, and NO audit row
     Test 6  UPDATE that matches 0 rows   -> NO audit row
     Test 7  UPDATE then ROLLBACK         -> the audit row is rolled back too
     Summary
   ===================================================================== */

USE RetailDB;
GO
SET NOCOUNT ON;
GO

/* =============== Test 1: single-row INSERT =============== */
PRINT '--- Test 1: single-row INSERT ---';

INSERT INTO dbo.Products (ProductName, CategoryID, SupplierID, UnitPrice, CostPrice, StockQty)
VALUES (N'Al-Noor Test Product A', 1, 1, 500.00, 350.00, 25);

/* Viva point: SCOPE_IDENTITY() returns the new ProductID (this scope only).
   @@IDENTITY returns the AuditID, because the trigger's INSERT ran last in the session. */
SELECT SCOPE_IDENTITY() AS [SCOPE_IDENTITY = new ProductID],
       @@IDENTITY       AS [@@IDENTITY = AuditID written by trigger];

SELECT TOP (1) AuditID, EventType, TableName, ProductID, EventTime, LoginName, OldValues, NewValues
FROM   dbo.ProductAudit
ORDER BY AuditID DESC;
GO

/* =============== Test 2: multi-row INSERT =============== */
PRINT '--- Test 2: multi-row INSERT (3 rows in ONE statement) ---';

INSERT INTO dbo.Products (ProductName, CategoryID, SupplierID, UnitPrice, CostPrice, StockQty)
VALUES (N'Al-Noor Test Product B', 2, 2, 300.00, 200.00, 40),
       (N'Al-Noor Test Product C', 3, 3, 750.00, 500.00, 15),
       (N'Al-Noor Test Product D', 4, 4, 120.00,  80.00, 60);

SELECT TOP (3) AuditID, EventType, ProductID, EventTime, NewValues
FROM   dbo.ProductAudit
ORDER BY AuditID DESC;
GO

/* =============== Test 3: multi-row UPDATE =============== */
PRINT '--- Test 3: multi-row UPDATE (10% price rise for every Snacks product) ---';

DECLARE @auditBefore BIGINT = (SELECT COUNT(*) FROM dbo.ProductAudit);
DECLARE @snacks      INT    = (SELECT COUNT(*)
                               FROM   dbo.Products   AS p
                               JOIN   dbo.Categories AS c ON c.CategoryID = p.CategoryID
                               WHERE  c.CategoryName = N'Snacks');

UPDATE p
SET    p.UnitPrice = CAST(p.UnitPrice * 1.10 AS DECIMAL(10,2))
FROM   dbo.Products   AS p
JOIN   dbo.Categories AS c ON c.CategoryID = p.CategoryID
WHERE  c.CategoryName = N'Snacks';

-- The proof that the trigger handles multi-row statements: both numbers must match
SELECT @snacks                                                AS ProductsUpdated,
       (SELECT COUNT(*) FROM dbo.ProductAudit) - @auditBefore AS AuditRowsWritten;

SELECT TOP (5) AuditID, EventType, ProductID, EventTime, OldValues, NewValues
FROM   dbo.ProductAudit
WHERE  EventType = 'UPDATE'
ORDER BY AuditID DESC;
GO

/* =============== Test 4: multi-row DELETE =============== */
PRINT '--- Test 4: multi-row DELETE (the 4 test products) ---';

DELETE FROM dbo.Products
WHERE  ProductName LIKE N'Al-Noor Test Product _';

SELECT TOP (4) AuditID, EventType, ProductID, EventTime, OldValues, NewValues
FROM   dbo.ProductAudit
ORDER BY AuditID DESC;
GO

/* =============== Test 5: DELETE blocked by a foreign key =============== */
PRINT '--- Test 5: DELETE of a product that has orders (FK violation) ---';

DECLARE @auditBefore BIGINT = (SELECT COUNT(*) FROM dbo.ProductAudit);
DECLARE @pid INT = (SELECT TOP (1) ProductID FROM dbo.OrderDetails);

BEGIN TRY
    DELETE FROM dbo.Products WHERE ProductID = @pid;
END TRY
BEGIN CATCH
    SELECT @pid             AS ProductID,
           ERROR_NUMBER()   AS ErrorNumber,     -- 547 = constraint conflict
           ERROR_MESSAGE()  AS ErrorMessage;
END CATCH;

/* The FK check fails BEFORE an AFTER trigger runs, so nothing is logged. */
SELECT (SELECT COUNT(*) FROM dbo.ProductAudit) - @auditBefore AS AuditRowsWritten;   -- expect 0
GO

/* =============== Test 6: UPDATE that matches no rows =============== */
PRINT '--- Test 6: UPDATE that affects 0 rows ---';

DECLARE @auditBefore BIGINT = (SELECT COUNT(*) FROM dbo.ProductAudit);

UPDATE dbo.Products SET StockQty = StockQty + 1 WHERE ProductID = -1;   -- no such product

/* The trigger still fires (once per statement) but exits early: no audit row. */
SELECT (SELECT COUNT(*) FROM dbo.ProductAudit) - @auditBefore AS AuditRowsWritten;   -- expect 0
GO

/* =============== Test 7: transaction rolled back =============== */
PRINT '--- Test 7: UPDATE inside a transaction, then ROLLBACK ---';

DECLARE @auditBefore BIGINT = (SELECT COUNT(*) FROM dbo.ProductAudit);

BEGIN TRANSACTION;
    UPDATE dbo.Products SET StockQty = StockQty + 1 WHERE ProductID = 1;
    SELECT (SELECT COUNT(*) FROM dbo.ProductAudit) - @auditBefore AS AuditRowsInsideTransaction;  -- 1
ROLLBACK TRANSACTION;

/* The trigger runs inside the same transaction as the UPDATE,
   so rolling back the UPDATE also removes its audit row. */
SELECT (SELECT COUNT(*) FROM dbo.ProductAudit) - @auditBefore AS AuditRowsAfterRollback;         -- 0
GO

/* =============== Summary =============== */
PRINT '--- Summary ---';

SELECT   EventType, COUNT(*) AS AuditRows
FROM     dbo.ProductAudit
GROUP BY EventType
ORDER BY EventType;

SELECT TOP (15) AuditID, EventType, TableName, ProductID, EventTime, LoginName, HostName, AppName
FROM   dbo.ProductAudit
ORDER BY AuditID DESC;
GO
