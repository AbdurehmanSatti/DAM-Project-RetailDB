/* =====================================================================
   02_tables.sql
   DAM Semester Project - Phase 2, Step 2
   Creates the 8 RetailDB tables with primary keys, foreign keys,
   CHECK constraints and defaults.

   Re-running this script DROPS and recreates all 8 tables (and their data).
   Run 03_seed_data.sql afterwards to refill them.

   NOTE: on purpose, there are NO non-clustered indexes on the
   foreign-key columns yet. Phase 4 adds them and measures the effect.
   (Each PRIMARY KEY still creates a clustered index automatically.)
   ===================================================================== */

USE RetailDB;
GO

/* Drop child tables before parent tables so foreign keys don't block the drop */
DROP TABLE IF EXISTS dbo.Payments;
DROP TABLE IF EXISTS dbo.OrderDetails;
DROP TABLE IF EXISTS dbo.Orders;
DROP TABLE IF EXISTS dbo.Products;
DROP TABLE IF EXISTS dbo.Employees;
DROP TABLE IF EXISTS dbo.Customers;
DROP TABLE IF EXISTS dbo.Suppliers;
DROP TABLE IF EXISTS dbo.Categories;
GO

/* ---------- 1. Categories ---------- */
CREATE TABLE dbo.Categories
(
    CategoryID    INT IDENTITY(1,1) NOT NULL,
    CategoryName  NVARCHAR(50)      NOT NULL,
    Description   NVARCHAR(200)     NULL,
    CONSTRAINT PK_Categories       PRIMARY KEY (CategoryID),
    CONSTRAINT UQ_Categories_Name  UNIQUE (CategoryName)
);
GO

/* ---------- 2. Suppliers ---------- */
CREATE TABLE dbo.Suppliers
(
    SupplierID    INT IDENTITY(1,1) NOT NULL,
    SupplierName  NVARCHAR(100)     NOT NULL,
    ContactName   NVARCHAR(100)     NULL,
    Phone         VARCHAR(20)       NULL,
    City          NVARCHAR(50)      NOT NULL,
    Country       NVARCHAR(50)      NOT NULL CONSTRAINT DF_Suppliers_Country DEFAULT (N'Pakistan'),
    CONSTRAINT PK_Suppliers PRIMARY KEY (SupplierID)
);
GO

/* ---------- 3. Products  (the DML trigger in Phase 3 is placed on this table) ---------- */
CREATE TABLE dbo.Products
(
    ProductID     INT IDENTITY(1,1) NOT NULL,
    ProductName   NVARCHAR(150)     NOT NULL,
    CategoryID    INT               NOT NULL,
    SupplierID    INT               NOT NULL,
    UnitPrice     DECIMAL(10,2)     NOT NULL,
    CostPrice     DECIMAL(10,2)     NOT NULL,
    StockQty      INT               NOT NULL CONSTRAINT DF_Products_Stock    DEFAULT (0),
    ReorderLevel  INT               NOT NULL CONSTRAINT DF_Products_Reorder  DEFAULT (10),
    IsActive      BIT               NOT NULL CONSTRAINT DF_Products_IsActive DEFAULT (1),
    CreatedAt     DATETIME2(0)      NOT NULL CONSTRAINT DF_Products_Created  DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Products            PRIMARY KEY (ProductID),
    CONSTRAINT FK_Products_Categories FOREIGN KEY (CategoryID) REFERENCES dbo.Categories (CategoryID),
    CONSTRAINT FK_Products_Suppliers  FOREIGN KEY (SupplierID) REFERENCES dbo.Suppliers  (SupplierID),
    CONSTRAINT CK_Products_UnitPrice  CHECK (UnitPrice > 0),
    CONSTRAINT CK_Products_CostPrice  CHECK (CostPrice > 0 AND CostPrice <= UnitPrice),
    CONSTRAINT CK_Products_Stock      CHECK (StockQty >= 0)
);
GO

/* ---------- 4. Customers ---------- */
CREATE TABLE dbo.Customers
(
    CustomerID      INT IDENTITY(1,1) NOT NULL,
    FirstName       NVARCHAR(50)      NOT NULL,
    LastName        NVARCHAR(50)      NOT NULL,
    Gender          CHAR(1)           NOT NULL,
    Email           VARCHAR(120)      NOT NULL,
    Phone           VARCHAR(20)       NULL,
    City            NVARCHAR(50)      NOT NULL,
    RegisteredDate  DATE              NOT NULL,
    CONSTRAINT PK_Customers        PRIMARY KEY (CustomerID),
    CONSTRAINT UQ_Customers_Email  UNIQUE (Email),
    CONSTRAINT CK_Customers_Gender CHECK (Gender IN ('M', 'F'))
);
GO

/* ---------- 5. Employees  (self-referencing: ManagerID -> EmployeeID) ---------- */
CREATE TABLE dbo.Employees
(
    EmployeeID  INT IDENTITY(1,1) NOT NULL,
    FirstName   NVARCHAR(50)      NOT NULL,
    LastName    NVARCHAR(50)      NOT NULL,
    Title       NVARCHAR(50)      NOT NULL,
    City        NVARCHAR(50)      NOT NULL,
    HireDate    DATE              NOT NULL,
    ManagerID   INT               NULL,
    CONSTRAINT PK_Employees         PRIMARY KEY (EmployeeID),
    CONSTRAINT FK_Employees_Manager FOREIGN KEY (ManagerID) REFERENCES dbo.Employees (EmployeeID)
);
GO

/* ---------- 6. Orders  (large table: partitioning candidate, split by OrderDate) ---------- */
CREATE TABLE dbo.Orders
(
    OrderID      INT IDENTITY(1,1) NOT NULL,
    CustomerID   INT               NOT NULL,
    EmployeeID   INT               NOT NULL,
    OrderDate    DATE              NOT NULL,
    Status       VARCHAR(20)       NOT NULL CONSTRAINT DF_Orders_Status DEFAULT ('Pending'),
    ShipCity     NVARCHAR(50)      NOT NULL,
    TotalAmount  DECIMAL(12,2)     NOT NULL CONSTRAINT DF_Orders_Total  DEFAULT (0),
    CONSTRAINT PK_Orders           PRIMARY KEY (OrderID),
    CONSTRAINT FK_Orders_Customers FOREIGN KEY (CustomerID) REFERENCES dbo.Customers (CustomerID),
    CONSTRAINT FK_Orders_Employees FOREIGN KEY (EmployeeID) REFERENCES dbo.Employees (EmployeeID),
    CONSTRAINT CK_Orders_Status    CHECK (Status IN ('Pending', 'Shipped', 'Delivered', 'Cancelled', 'Returned')),
    CONSTRAINT CK_Orders_Total     CHECK (TotalAmount >= 0)
);
GO

/* ---------- 7. OrderDetails  (largest table: used for indexing tests) ---------- */
CREATE TABLE dbo.OrderDetails
(
    OrderDetailID  INT IDENTITY(1,1) NOT NULL,
    OrderID        INT               NOT NULL,
    ProductID      INT               NOT NULL,
    Quantity       INT               NOT NULL,
    UnitPrice      DECIMAL(10,2)     NOT NULL,
    Discount       DECIMAL(4,2)      NOT NULL CONSTRAINT DF_OrderDetails_Discount DEFAULT (0),
    LineTotal      AS CAST(Quantity * UnitPrice * (1 - Discount) AS DECIMAL(12,2)) PERSISTED,
    CONSTRAINT PK_OrderDetails          PRIMARY KEY (OrderDetailID),
    CONSTRAINT FK_OrderDetails_Orders   FOREIGN KEY (OrderID)   REFERENCES dbo.Orders   (OrderID),
    CONSTRAINT FK_OrderDetails_Products FOREIGN KEY (ProductID) REFERENCES dbo.Products (ProductID),
    CONSTRAINT CK_OrderDetails_Qty      CHECK (Quantity > 0),
    CONSTRAINT CK_OrderDetails_Price    CHECK (UnitPrice > 0),
    CONSTRAINT CK_OrderDetails_Discount CHECK (Discount BETWEEN 0 AND 0.50)
);
GO

/* ---------- 8. Payments ---------- */
CREATE TABLE dbo.Payments
(
    PaymentID      INT IDENTITY(1,1) NOT NULL,
    OrderID        INT               NOT NULL,
    PaymentDate    DATE              NOT NULL,
    Amount         DECIMAL(12,2)     NOT NULL,
    PaymentMethod  VARCHAR(20)       NOT NULL,
    CONSTRAINT PK_Payments        PRIMARY KEY (PaymentID),
    CONSTRAINT FK_Payments_Orders FOREIGN KEY (OrderID) REFERENCES dbo.Orders (OrderID),
    CONSTRAINT CK_Payments_Amount CHECK (Amount > 0),
    CONSTRAINT CK_Payments_Method CHECK (PaymentMethod IN ('Cash', 'Card', 'JazzCash', 'EasyPaisa', 'Bank Transfer'))
);
GO

/* ---------- Verification (screenshot these) ---------- */

-- Tables and their column counts
SELECT  t.name           AS TableName,
        COUNT(c.column_id) AS Columns
FROM    sys.tables  AS t
JOIN    sys.columns AS c ON c.object_id = t.object_id
GROUP BY t.name
ORDER BY t.name;

-- All constraints (PK, FK, UNIQUE, CHECK, DEFAULT)
SELECT  OBJECT_NAME(parent_object_id) AS TableName,
        name                          AS ConstraintName,
        type_desc                     AS ConstraintType
FROM    sys.objects
WHERE   type IN ('PK', 'F', 'UQ', 'C', 'D')
ORDER BY TableName, ConstraintType, ConstraintName;

-- Foreign-key relationships (child -> parent)
SELECT  fk.name                                AS ForeignKey,
        OBJECT_NAME(fk.parent_object_id)       AS ChildTable,
        COL_NAME(fkc.parent_object_id, fkc.parent_column_id)          AS ChildColumn,
        OBJECT_NAME(fk.referenced_object_id)   AS ParentTable,
        COL_NAME(fkc.referenced_object_id, fkc.referenced_column_id)  AS ParentColumn
FROM    sys.foreign_keys        AS fk
JOIN    sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
ORDER BY ChildTable;
GO
