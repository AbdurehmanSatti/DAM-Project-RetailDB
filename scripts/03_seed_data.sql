/* =====================================================================
   03_seed_data.sql
   DAM Semester Project - Phase 2, Step 3
   Fills RetailDB with realistic sample data (Pakistani retail context).

   Target volumes (change them in the DECLARE block below):
       Categories      12
       Suppliers      100
       Products     2,000
       Employees       50
       Customers   20,000
       Orders     500,000   (spread over 2021-01-01 .. 2025-12-31)
       OrderDetails ~1.75 million (1-6 lines per order)
       Payments   ~460,000  (one per order that is not Pending/Cancelled)

   Run AFTER 02_tables.sql, on empty tables.
   Expected run time: roughly 1-4 minutes. Watch the Messages tab for progress.

   Technique: set-based generation. A numbers table (#Nums) is joined to
   lookup lists (names, cities, items). Random values come from
   CHECKSUM(NEWID()) and are first stored in "stage" temp tables, so each
   random value is generated exactly once per row.
   ===================================================================== */

USE RetailDB;
GO
SET NOCOUNT ON;

DECLARE @Customers  INT  = 20000,
        @Products   INT  = 2000,     -- keep <= 2700 (60 items x 15 brands x 3 variants)
        @Suppliers  INT  = 100,      -- keep at 100 (20 name prefixes x 5 suffixes)
        @Employees  INT  = 50,
        @Orders     INT  = 500000,
        @StartDate  DATE = '2021-01-01',
        @Days       INT  = 1826;     -- 2021-01-01 .. 2025-12-31 (5 years incl. leap day 2024)

DECLARE @t0 DATETIME2 = SYSDATETIME(), @msg NVARCHAR(200);

/* ---------- Safety check: tables must be empty ---------- */
IF EXISTS (SELECT 1 FROM dbo.Categories) OR EXISTS (SELECT 1 FROM dbo.Orders)
BEGIN
    RAISERROR('Tables already contain data. Run 02_tables.sql first to reset them, then run this script again.', 16, 1);
    RETURN;
END;

/* =====================================================================
   0. Helper tables
   ===================================================================== */
RAISERROR('0/8  Building helper tables...', 0, 1) WITH NOWAIT;

-- Numbers 1..@Orders (cross-joined CTE: 10 -> 100 -> 10,000 -> 100,000,000; TOP stops early)
DROP TABLE IF EXISTS #Nums;
WITH L0 AS (SELECT 1 AS c FROM (VALUES (1),(1),(1),(1),(1),(1),(1),(1),(1),(1)) AS v(c)),
     L1 AS (SELECT 1 AS c FROM L0 AS a CROSS JOIN L0 AS b),
     L2 AS (SELECT 1 AS c FROM L1 AS a CROSS JOIN L1 AS b),
     L3 AS (SELECT 1 AS c FROM L2 AS a CROSS JOIN L2 AS b)
SELECT TOP (@Orders) CAST(ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS INT) AS n
INTO   #Nums
FROM   L3;
CREATE UNIQUE CLUSTERED INDEX IX_Nums ON #Nums (n);

DROP TABLE IF EXISTS #Cities;
CREATE TABLE #Cities (idx INT PRIMARY KEY, City NVARCHAR(50) NOT NULL);
INSERT INTO #Cities VALUES
 (1,N'Karachi'),(2,N'Lahore'),(3,N'Islamabad'),(4,N'Rawalpindi'),(5,N'Faisalabad'),(6,N'Multan'),
 (7,N'Peshawar'),(8,N'Quetta'),(9,N'Sialkot'),(10,N'Gujranwala'),(11,N'Hyderabad'),(12,N'Abbottabad');

DROP TABLE IF EXISTS #FirstNames;
CREATE TABLE #FirstNames (idx INT PRIMARY KEY, FirstName NVARCHAR(50) NOT NULL, Gender CHAR(1) NOT NULL);
INSERT INTO #FirstNames VALUES
 (1,N'Ahmed','M'),(2,N'Ali','M'),(3,N'Hassan','M'),(4,N'Usman','M'),(5,N'Bilal','M'),
 (6,N'Hamza','M'),(7,N'Zain','M'),(8,N'Omar','M'),(9,N'Faisal','M'),(10,N'Imran','M'),
 (11,N'Kamran','M'),(12,N'Saad','M'),(13,N'Talha','M'),(14,N'Fahad','M'),(15,N'Danish','M'),
 (16,N'Asad','M'),(17,N'Junaid','M'),(18,N'Waqas','M'),(19,N'Noman','M'),(20,N'Haris','M'),
 (21,N'Ayesha','F'),(22,N'Fatima','F'),(23,N'Zainab','F'),(24,N'Maryam','F'),(25,N'Sana','F'),
 (26,N'Hira','F'),(27,N'Iqra','F'),(28,N'Amna','F'),(29,N'Mahnoor','F'),(30,N'Areeba','F'),
 (31,N'Noor','F'),(32,N'Rabia','F'),(33,N'Sadia','F'),(34,N'Komal','F'),(35,N'Mehwish','F'),
 (36,N'Anum','F'),(37,N'Laiba','F'),(38,N'Saba','F'),(39,N'Hafsa','F'),(40,N'Khadija','F');

DROP TABLE IF EXISTS #LastNames;
CREATE TABLE #LastNames (idx INT PRIMARY KEY, LastName NVARCHAR(50) NOT NULL);
INSERT INTO #LastNames VALUES
 (1,N'Khan'),(2,N'Ahmed'),(3,N'Malik'),(4,N'Butt'),(5,N'Qureshi'),(6,N'Sheikh'),(7,N'Chaudhry'),
 (8,N'Siddiqui'),(9,N'Raza'),(10,N'Hussain'),(11,N'Mirza'),(12,N'Abbasi'),(13,N'Javed'),(14,N'Iqbal'),
 (15,N'Shah'),(16,N'Awan'),(17,N'Rana'),(18,N'Baig'),(19,N'Hashmi'),(20,N'Farooq');

-- 12 categories x 5 items, with a base price in PKR
DROP TABLE IF EXISTS #Items;
CREATE TABLE #Items (idx INT PRIMARY KEY, CategoryName NVARCHAR(50) NOT NULL, ItemName NVARCHAR(80) NOT NULL, BasePrice DECIMAL(10,2) NOT NULL);
INSERT INTO #Items VALUES
 (1,N'Groceries',N'Basmati Rice 5kg',1800),(2,N'Groceries',N'Wheat Flour 10kg',1500),(3,N'Groceries',N'Cooking Oil 5L',2900),
 (4,N'Groceries',N'Sugar 1kg',160),(5,N'Groceries',N'Red Lentils 1kg',380),
 (6,N'Beverages',N'Green Tea 100 Bags',650),(7,N'Beverages',N'Black Tea 950g',1700),(8,N'Beverages',N'Mineral Water 1.5L',90),
 (9,N'Beverages',N'Mango Juice 1L',280),(10,N'Beverages',N'Instant Coffee 100g',950),
 (11,N'Dairy',N'Fresh Milk 1L',220),(12,N'Dairy',N'Yogurt 1kg',280),(13,N'Dairy',N'Cheddar Cheese 200g',650),
 (14,N'Dairy',N'Butter 200g',520),(15,N'Dairy',N'Cream 200ml',240),
 (16,N'Snacks',N'Potato Chips 150g',180),(17,N'Snacks',N'Chocolate Biscuits',120),(18,N'Snacks',N'Salted Nimko 400g',350),
 (19,N'Snacks',N'Chocolate Bar',150),(20,N'Snacks',N'Roasted Peanuts 250g',300),
 (21,N'Personal Care',N'Shampoo 400ml',850),(22,N'Personal Care',N'Bath Soap',140),(23,N'Personal Care',N'Toothpaste 150g',320),
 (24,N'Personal Care',N'Face Wash 100ml',550),(25,N'Personal Care',N'Body Lotion 400ml',900),
 (26,N'Household',N'Detergent Powder 2kg',1100),(27,N'Household',N'Dishwash Liquid 1L',480),(28,N'Household',N'Floor Cleaner 1L',520),
 (29,N'Household',N'Toilet Cleaner 500ml',350),(30,N'Household',N'Tissue Box',220),
 (31,N'Electronics',N'LED Bulb 12W',450),(32,N'Electronics',N'Extension Board',1600),(33,N'Electronics',N'Electric Kettle',4500),
 (34,N'Electronics',N'Steam Iron',5200),(35,N'Electronics',N'Hair Dryer',3800),
 (36,N'Mobile Accessories',N'USB-C Cable',650),(37,N'Mobile Accessories',N'Fast Charger 25W',2200),(38,N'Mobile Accessories',N'Power Bank 10000mAh',4800),
 (39,N'Mobile Accessories',N'Wireless Earbuds',5500),(40,N'Mobile Accessories',N'Phone Cover',700),
 (41,N'Clothing',N'Cotton T-Shirt',1500),(42,N'Clothing',N'Lawn Suit 3pc',4500),(43,N'Clothing',N'Denim Jeans',3200),
 (44,N'Clothing',N'Kurta Shalwar',3800),(45,N'Clothing',N'Winter Hoodie',2800),
 (46,N'Footwear',N'Sports Shoes',6500),(47,N'Footwear',N'Leather Sandals',3200),(48,N'Footwear',N'Formal Shoes',7500),
 (49,N'Footwear',N'Kids Shoes',2400),(50,N'Footwear',N'Slippers',900),
 (51,N'Stationery',N'Notebook 200 Pages',250),(52,N'Stationery',N'Ball Pens Pack of 10',300),(53,N'Stationery',N'Geometry Box',450),
 (54,N'Stationery',N'School Bag',2800),(55,N'Stationery',N'Highlighter Set',400),
 (56,N'Kitchenware',N'Non-stick Frying Pan',3500),(57,N'Kitchenware',N'Pressure Cooker 5L',6800),(58,N'Kitchenware',N'Dinner Set 32pc',9500),
 (59,N'Kitchenware',N'Glass Set 6pc',1200),(60,N'Kitchenware',N'Kitchen Knife Set',1800);

DROP TABLE IF EXISTS #Brands;
CREATE TABLE #Brands (idx INT PRIMARY KEY, Brand NVARCHAR(30) NOT NULL);
INSERT INTO #Brands VALUES
 (1,N'Al-Noor'),(2,N'Shaheen'),(3,N'Mehran'),(4,N'Indus'),(5,N'Crescent'),(6,N'Falcon'),(7,N'Royal Crown'),
 (8,N'Kohsar'),(9,N'Green Valley'),(10,N'Pak Star'),(11,N'Saffron'),(12,N'Everfresh'),(13,N'Prime Choice'),
 (14,N'Margalla'),(15,N'Chenab');

DECLARE @CityCount  INT = (SELECT COUNT(*) FROM #Cities),
        @FirstCount INT = (SELECT COUNT(*) FROM #FirstNames),
        @LastCount  INT = (SELECT COUNT(*) FROM #LastNames),
        @ItemCount  INT = (SELECT COUNT(*) FROM #Items),
        @BrandCount INT = (SELECT COUNT(*) FROM #Brands);

/* =====================================================================
   1. Categories (12)
   ===================================================================== */
RAISERROR('1/8  Categories...', 0, 1) WITH NOWAIT;

INSERT INTO dbo.Categories (CategoryName, Description)
SELECT   CategoryName, CONCAT(CategoryName, N' products')
FROM     #Items
GROUP BY CategoryName
ORDER BY MIN(idx);

/* =====================================================================
   2. Suppliers (100)
   ===================================================================== */
RAISERROR('2/8  Suppliers...', 0, 1) WITH NOWAIT;

DROP TABLE IF EXISTS #SupStage;
SELECT n,
       1 + ABS(CHECKSUM(NEWID()) % @FirstCount) AS fIdx,
       1 + ABS(CHECKSUM(NEWID()) % @LastCount)  AS lIdx,
       1 + ABS(CHECKSUM(NEWID()) % @CityCount)  AS cIdx
INTO   #SupStage
FROM   #Nums
WHERE  n <= @Suppliers;

INSERT INTO dbo.Suppliers (SupplierName, ContactName, Phone, City)
SELECT CONCAT(px.Prefix, N' ', sx.Suffix),
       CONCAT(f.FirstName, N' ', l.LastName),
       CONCAT('03', RIGHT(CONCAT('000000000', ABS(CHECKSUM(NEWID()) % 1000000000)), 9)),
       c.City
FROM   #SupStage AS s
JOIN   (VALUES (1,N'Al-Noor'),(2,N'Madina'),(3,N'Crescent'),(4,N'Indus'),(5,N'Mehran'),
               (6,N'Shaheen'),(7,N'Chenab'),(8,N'Ravi'),(9,N'Margalla'),(10,N'Kohinoor'),
               (11,N'Falcon'),(12,N'Royal'),(13,N'Pak Star'),(14,N'Green Valley'),(15,N'Saffron'),
               (16,N'Everfresh'),(17,N'Prime'),(18,N'Zamzam'),(19,N'Kohsar'),(20,N'Sunrise')) AS px(idx, Prefix)
       ON px.idx = ((s.n - 1) % 20) + 1
JOIN   (VALUES (1,N'Traders'),(2,N'Distributors'),(3,N'Enterprises'),(4,N'Wholesale'),(5,N'& Sons')) AS sx(idx, Suffix)
       ON sx.idx = ((s.n - 1) / 20) % 5 + 1
JOIN   #FirstNames AS f ON f.idx = s.fIdx
JOIN   #LastNames  AS l ON l.idx = s.lIdx
JOIN   #Cities     AS c ON c.idx = s.cIdx
ORDER BY s.n;

/* =====================================================================
   3. Products (2,000)  = brand + item + variant
   ===================================================================== */
RAISERROR('3/8  Products...', 0, 1) WITH NOWAIT;

DROP TABLE IF EXISTS #ProdStage;
SELECT n,
       ((n - 1) % @ItemCount) + 1                         AS itemIdx,
       (((n - 1) / @ItemCount) % @BrandCount) + 1         AS brandIdx,
       (n - 1) / (@ItemCount * @BrandCount)               AS variantIdx,   -- 0, 1, 2
       0.80 + ABS(CHECKSUM(NEWID()) % 41) / 100.0         AS priceFactor,  -- 0.80 .. 1.20
       0.60 + ABS(CHECKSUM(NEWID()) % 26) / 100.0         AS costFactor,   -- 0.60 .. 0.85
       ABS(CHECKSUM(NEWID()) % 501)                       AS stock,        -- 0 .. 500
       1 + ABS(CHECKSUM(NEWID()) % @Suppliers)            AS supIdx,
       CASE WHEN ABS(CHECKSUM(NEWID()) % 100) < 3 THEN 0 ELSE 1 END AS isActive  -- ~3% discontinued
INTO   #ProdStage
FROM   #Nums
WHERE  n <= @Products;

INSERT INTO dbo.Products (ProductName, CategoryID, SupplierID, UnitPrice, CostPrice, StockQty, ReorderLevel, IsActive)
SELECT CONCAT(b.Brand, N' ', i.ItemName, v.Suffix),
       cat.CategoryID,
       s.supIdx,
       pr.UnitPrice,
       CAST(pr.UnitPrice * s.costFactor AS DECIMAL(10,2)),
       s.stock,
       20,
       s.isActive
FROM   #ProdStage AS s
JOIN   #Items     AS i ON i.idx = s.itemIdx
JOIN   #Brands    AS b ON b.idx = s.brandIdx
JOIN   (VALUES (0, N'',             1.0),
               (1, N' Premium',     1.3),
               (2, N' Value Pack',  1.8)) AS v(vIdx, Suffix, Mult)
       ON v.vIdx = s.variantIdx
JOIN   dbo.Categories AS cat ON cat.CategoryName = i.CategoryName
CROSS APPLY (SELECT CAST(ROUND(i.BasePrice * v.Mult * s.priceFactor, 0) AS DECIMAL(10,2)) AS UnitPrice) AS pr
ORDER BY s.n;

/* =====================================================================
   4. Employees (50)  - 1 store manager, 5 branch managers, staff
   ===================================================================== */
RAISERROR('4/8  Employees...', 0, 1) WITH NOWAIT;

DROP TABLE IF EXISTS #EmpStage;
SELECT n,
       1 + ABS(CHECKSUM(NEWID()) % @FirstCount) AS fIdx,
       1 + ABS(CHECKSUM(NEWID()) % @LastCount)  AS lIdx,
       1 + ABS(CHECKSUM(NEWID()) % @CityCount)  AS cIdx,
       ABS(CHECKSUM(NEWID()) % 1095)            AS hireOff    -- hired 2018-2020
INTO   #EmpStage
FROM   #Nums
WHERE  n <= @Employees;

INSERT INTO dbo.Employees (FirstName, LastName, Title, City, HireDate)
SELECT f.FirstName,
       l.LastName,
       CASE WHEN s.n = 1          THEN N'Store Manager'
            WHEN s.n BETWEEN 2 AND 6 THEN N'Branch Manager'
            WHEN s.n % 3 = 0      THEN N'Cashier'
            ELSE                       N'Sales Associate' END,
       c.City,
       DATEADD(DAY, s.hireOff, '2018-01-01')
FROM   #EmpStage   AS s
JOIN   #FirstNames AS f ON f.idx = s.fIdx
JOIN   #LastNames  AS l ON l.idx = s.lIdx
JOIN   #Cities     AS c ON c.idx = s.cIdx
ORDER BY s.n;

-- Reporting lines: branch managers -> store manager (1); staff -> one of the branch managers (2..6)
UPDATE dbo.Employees
SET    ManagerID = CASE WHEN EmployeeID BETWEEN 2 AND 6 THEN 1
                        ELSE 2 + (EmployeeID % 5) END
WHERE  EmployeeID > 1;

/* =====================================================================
   5. Customers (20,000)
   ===================================================================== */
RAISERROR('5/8  Customers...', 0, 1) WITH NOWAIT;

DROP TABLE IF EXISTS #CustStage;
SELECT n,
       1 + ABS(CHECKSUM(NEWID()) % @FirstCount) AS fIdx,
       1 + ABS(CHECKSUM(NEWID()) % @LastCount)  AS lIdx,
       1 + ABS(CHECKSUM(NEWID()) % @CityCount)  AS cIdx,
       ABS(CHECKSUM(NEWID()) % 730)             AS regOff     -- registered during 2019-2020
INTO   #CustStage
FROM   #Nums
WHERE  n <= @Customers;

INSERT INTO dbo.Customers (FirstName, LastName, Gender, Email, Phone, City, RegisteredDate)
SELECT f.FirstName,
       l.LastName,
       f.Gender,
       LOWER(CONCAT(f.FirstName, '.', l.LastName, s.n, '@example.com')),
       CONCAT('03', RIGHT(CONCAT('000000000', ABS(CHECKSUM(NEWID()) % 1000000000)), 9)),
       c.City,
       DATEADD(DAY, -1 - s.regOff, @StartDate)
FROM   #CustStage  AS s
JOIN   #FirstNames AS f ON f.idx = s.fIdx
JOIN   #LastNames  AS l ON l.idx = s.lIdx
JOIN   #Cities     AS c ON c.idx = s.cIdx
ORDER BY s.n;

/* =====================================================================
   6. Orders (500,000) - OrderIDs increase with OrderDate, like a real system
   ===================================================================== */
RAISERROR('6/8  Orders (500,000 rows)...', 0, 1) WITH NOWAIT;

DROP TABLE IF EXISTS #OrderStage;
SELECT n,
       1 + ABS(CHECKSUM(NEWID()) % @Customers) AS custId,
       1 + ABS(CHECKSUM(NEWID()) % @Employees) AS empId,
       ABS(CHECKSUM(NEWID()) % @Days)          AS dayOff,
       ABS(CHECKSUM(NEWID()) % 100)            AS statusRoll
INTO   #OrderStage
FROM   #Nums
WHERE  n <= @Orders;

INSERT INTO dbo.Orders (CustomerID, EmployeeID, OrderDate, Status, ShipCity)
SELECT s.custId,
       s.empId,
       DATEADD(DAY, s.dayOff, @StartDate),
       CASE WHEN s.dayOff < @Days - 60      -- older orders are finished
            THEN CASE WHEN s.statusRoll < 90 THEN 'Delivered'
                      WHEN s.statusRoll < 96 THEN 'Cancelled'
                      ELSE 'Returned' END
            ELSE CASE WHEN s.statusRoll < 40 THEN 'Delivered'   -- last 60 days: some still open
                      WHEN s.statusRoll < 70 THEN 'Shipped'
                      WHEN s.statusRoll < 92 THEN 'Pending'
                      ELSE 'Cancelled' END
       END,
       cu.City                              -- ship to the customer's city
FROM   #OrderStage  AS s
JOIN   dbo.Customers AS cu ON cu.CustomerID = s.custId
ORDER BY s.dayOff, s.n;

SET @msg = CONCAT('     Orders done after ', DATEDIFF(SECOND, @t0, SYSDATETIME()), ' s');
RAISERROR(@msg, 0, 1) WITH NOWAIT;

/* =====================================================================
   7. OrderDetails (~1.75 million): 1-6 lines per order, no repeated product within an order
   ===================================================================== */
RAISERROR('7/8  OrderDetails (~1.75 million rows, the slowest step)...', 0, 1) WITH NOWAIT;

INSERT INTO dbo.OrderDetails (OrderID, ProductID, Quantity, UnitPrice, Discount)
SELECT o.OrderID,
       p.ProductID,
       1 + ABS(CHECKSUM(CONCAT(o.OrderID, '-', n.n, 'Q')) % 5),          -- quantity 1..5
       p.UnitPrice,
       CASE ABS(CHECKSUM(CONCAT(o.OrderID, '-', n.n, 'D')) % 20)
            WHEN 0 THEN 0.10 WHEN 1 THEN 0.10                             -- 10% of lines: 10% off
            WHEN 2 THEN 0.05 WHEN 3 THEN 0.05 WHEN 4 THEN 0.05            -- 15% of lines:  5% off
            ELSE 0 END
FROM   dbo.Orders AS o
CROSS APPLY (SELECT 1 + ABS(CHECKSUM(CONCAT(o.OrderID, 'L')) % 6) AS Lines) AS lc
JOIN   #Nums        AS n ON n.n <= lc.Lines
JOIN   dbo.Products AS p ON p.ProductID = ((o.OrderID * 1543 + n.n * 263) % @Products) + 1;

SET @msg = CONCAT('     OrderDetails done after ', DATEDIFF(SECOND, @t0, SYSDATETIME()), ' s');
RAISERROR(@msg, 0, 1) WITH NOWAIT;

-- Order totals = sum of their lines
UPDATE o
SET    TotalAmount = t.Total
FROM   dbo.Orders AS o
JOIN   (SELECT OrderID, SUM(LineTotal) AS Total
        FROM   dbo.OrderDetails
        GROUP BY OrderID) AS t
       ON t.OrderID = o.OrderID;

/* =====================================================================
   8. Payments: one per Shipped / Delivered / Returned order
   ===================================================================== */
RAISERROR('8/8  Payments...', 0, 1) WITH NOWAIT;

INSERT INTO dbo.Payments (OrderID, PaymentDate, Amount, PaymentMethod)
SELECT o.OrderID,
       DATEADD(DAY, ABS(CHECKSUM(CONCAT(o.OrderID, 'PD')) % 4), o.OrderDate),   -- paid 0-3 days after ordering
       o.TotalAmount,
       CASE ABS(CHECKSUM(CONCAT(o.OrderID, 'PM')) % 10)
            WHEN 0 THEN 'Bank Transfer'
            WHEN 1 THEN 'EasyPaisa' WHEN 2 THEN 'EasyPaisa'
            WHEN 3 THEN 'JazzCash'  WHEN 4 THEN 'JazzCash'
            WHEN 5 THEN 'Card'      WHEN 6 THEN 'Card'
            ELSE 'Cash' END
FROM   dbo.Orders AS o
WHERE  o.Status IN ('Shipped', 'Delivered', 'Returned');

SET @msg = CONCAT('DONE. Total time: ', DATEDIFF(SECOND, @t0, SYSDATETIME()), ' seconds');
RAISERROR(@msg, 0, 1) WITH NOWAIT;
GO

/* =====================================================================
   Verification (screenshot these for the report)
   ===================================================================== */
USE RetailDB;

-- Row counts per table
SELECT 'Categories'   AS TableName, COUNT(*) AS TotalRows FROM dbo.Categories   UNION ALL
SELECT 'Suppliers',                 COUNT(*)              FROM dbo.Suppliers    UNION ALL
SELECT 'Products',                  COUNT(*)              FROM dbo.Products     UNION ALL
SELECT 'Employees',                 COUNT(*)              FROM dbo.Employees    UNION ALL
SELECT 'Customers',                 COUNT(*)              FROM dbo.Customers    UNION ALL
SELECT 'Orders',                    COUNT(*)              FROM dbo.Orders       UNION ALL
SELECT 'OrderDetails',              COUNT(*)              FROM dbo.OrderDetails UNION ALL
SELECT 'Payments',                  COUNT(*)              FROM dbo.Payments;

-- Orders per year (shows why OrderDate is a good partitioning key in Phase 5)
SELECT   YEAR(OrderDate)  AS OrderYear,
         COUNT(*)         AS Orders,
         SUM(TotalAmount) AS Revenue
FROM     dbo.Orders
GROUP BY YEAR(OrderDate)
ORDER BY OrderYear;

-- A sample of the data
SELECT TOP (10) o.OrderID, o.OrderDate, o.Status, c.FirstName + N' ' + c.LastName AS Customer,
                o.ShipCity, o.TotalAmount
FROM   dbo.Orders    AS o
JOIN   dbo.Customers AS c ON c.CustomerID = o.CustomerID
ORDER BY o.OrderID DESC;

-- Database size after loading
EXEC sp_spaceused;
GO
