/* =====================================================================
   04_trigger.sql
   DAM Semester Project - Phase 3 (Rubric item 1: DML trigger + audit table, 3 marks)

   Creates:
     1. dbo.ProductAudit        - the audit (log) table
     2. dbo.trg_Products_Audit  - ONE trigger that fires AFTER INSERT, UPDATE
                                  or DELETE on dbo.Products

   Requirement from the brief, and where it is met:
     event type      -> ProductAudit.EventType   ('INSERT' / 'UPDATE' / 'DELETE')
     affected table  -> ProductAudit.TableName   ('dbo.Products')
     timestamp       -> ProductAudit.EventTime   (SYSDATETIME, millisecond precision)
     primary key(s)  -> ProductAudit.ProductID   (one audit row per affected product)

   Extras (beyond the brief): who made the change (login, host, application)
   and a JSON snapshot of the row before and after the change.

   Re-running this script recreates the audit table (old audit rows are lost).
   ===================================================================== */

USE RetailDB;
GO

/* ---------- 1. Audit table ---------- */
DROP TABLE IF EXISTS dbo.ProductAudit;
GO

CREATE TABLE dbo.ProductAudit
(
    AuditID    BIGINT IDENTITY(1,1) NOT NULL,
    EventType  VARCHAR(10)          NOT NULL,
    TableName  NVARCHAR(128)        NOT NULL CONSTRAINT DF_ProductAudit_Table DEFAULT (N'dbo.Products'),
    ProductID  INT                  NOT NULL,      -- primary key of the affected Products row
    EventTime  DATETIME2(3)         NOT NULL CONSTRAINT DF_ProductAudit_Time  DEFAULT (SYSDATETIME()),
    LoginName  NVARCHAR(128)        NOT NULL CONSTRAINT DF_ProductAudit_Login DEFAULT (ORIGINAL_LOGIN()),
    HostName   NVARCHAR(128)        NULL     CONSTRAINT DF_ProductAudit_Host  DEFAULT (HOST_NAME()),
    AppName    NVARCHAR(128)        NULL     CONSTRAINT DF_ProductAudit_App   DEFAULT (APP_NAME()),
    OldValues  NVARCHAR(MAX)        NULL,          -- JSON: row before the change (UPDATE, DELETE)
    NewValues  NVARCHAR(MAX)        NULL,          -- JSON: row after the change  (INSERT, UPDATE)
    CONSTRAINT PK_ProductAudit       PRIMARY KEY (AuditID),
    CONSTRAINT CK_ProductAudit_Event CHECK (EventType IN ('INSERT', 'UPDATE', 'DELETE'))
);
/* Deliberately NO foreign key to Products: audit rows must survive
   after the product itself has been deleted. */
GO

/* ---------- 2. The trigger ---------- */
CREATE OR ALTER TRIGGER dbo.trg_Products_Audit
ON dbo.Products
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;   -- don't send extra "(n rows affected)" messages to the caller

    /* A trigger fires once per STATEMENT, not once per row.
       If the statement touched no rows (e.g. UPDATE ... WHERE 1 = 0), log nothing. */
    IF NOT EXISTS (SELECT 1 FROM inserted)
       AND NOT EXISTS (SELECT 1 FROM deleted)
        RETURN;

    /* inserted = new versions of the rows, deleted = old versions.
         INSERT : rows only in inserted
         DELETE : rows only in deleted
         UPDATE : rows in both (matched on the primary key)
       A FULL OUTER JOIN on ProductID classifies every affected row in one
       set-based statement, so multi-row statements are logged correctly. */
    INSERT INTO dbo.ProductAudit (EventType, TableName, ProductID, OldValues, NewValues)
    SELECT  CASE
                WHEN i.ProductID IS NOT NULL AND d.ProductID IS NOT NULL THEN 'UPDATE'
                WHEN i.ProductID IS NOT NULL                             THEN 'INSERT'
                ELSE                                                          'DELETE'
            END,
            N'dbo.Products',
            COALESCE(i.ProductID, d.ProductID),
            (SELECT d.ProductName, d.UnitPrice, d.CostPrice, d.StockQty, d.IsActive
             WHERE  d.ProductID IS NOT NULL
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
            (SELECT i.ProductName, i.UnitPrice, i.CostPrice, i.StockQty, i.IsActive
             WHERE  i.ProductID IS NOT NULL
             FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)
    FROM    inserted AS i
    FULL OUTER JOIN deleted AS d
            ON d.ProductID = i.ProductID;
END;
GO

/* ---------- Verification (screenshot) ---------- */
SELECT  t.name                   AS TriggerName,
        OBJECT_NAME(t.parent_id) AS OnTable,
        te.type_desc             AS FiresOn,
        CASE WHEN t.is_instead_of_trigger = 1 THEN 'INSTEAD OF' ELSE 'AFTER' END AS Timing,
        t.is_disabled            AS IsDisabled,
        t.create_date            AS CreatedOn
FROM    sys.triggers       AS t
JOIN    sys.trigger_events AS te ON te.object_id = t.object_id
WHERE   t.name = N'trg_Products_Audit';

SELECT COUNT(*) AS AuditRowsSoFar FROM dbo.ProductAudit;   -- should be 0
GO
