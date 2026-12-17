# RetailDB: Performance, Partitioning and Backup & Recovery

A Database Administration and Management (DAM) project on **Microsoft SQL Server 2025**. It builds **RetailDB**, a retail-chain database with about 2.8 million rows, and implements and measures four administration tasks: a DML audit trigger, indexing, table partitioning, and an automated backup and restore plan.

Group project for **Database Administration and Management**, BSIT 7-A, Bahria University Islamabad Campus. Submitted to Ms. Mehwish Pervaiz.

The full write-up, with screenshots, is in [report/DAM_Project_Report.pdf](report/DAM_Project_Report.pdf).

## What's inside

| Part | What was built | Key result |
|---|---|---|
| **1. DML trigger** | One set-based `AFTER INSERT, UPDATE, DELETE` trigger on `Products` that writes to an audit table (event type, table, time, primary key, login, old and new values as JSON) | 7 tests pass. One UPDATE of 171 products logged exactly 171 audit rows |
| **2. Indexing** | Clustered and non-clustered indexes, measured on heap copies of the tables with a cold cache | 98 to 99.8% fewer reads on selective lookups, joins and TOP-N. Inserts became much slower |
| **3. Partitioning** | Yearly `RANGE RIGHT` partitioning with one filegroup per year, plus a sliding-window demo | About 80% fewer reads for date-filtered queries. Archiving a year took 0.57 s with `SWITCH`, against 8.6 s for `DELETE` |
| **4. Backup plan** | Full, differential and log backups with `CHECKSUM` and compression, automated with SQL Server Agent | RPO 15 minutes, RTO 1 hour. A point-in-time restore recovered 465,871 deleted rows in 41.6 s |

## Database design

Eight tables, all with primary keys, foreign keys, CHECK constraints and defaults (37 constraints in total).

| Table | Rows |
|---|---:|
| Categories | 12 |
| Suppliers | 100 |
| Products | 2,000 |
| Employees | 50 |
| Customers | 20,000 |
| Orders (2021 to 2025) | 500,000 |
| OrderDetails | 2,000,004 |
| Payments | 465,871 |

The data is generated inside SQL Server with one set-based script (no row-by-row loops).

![ERD](diagrams/ERD.png)

## Results

### Indexing

![Indexing performance](diagrams/fig4_indexing_performance.png)

| Query | Logical reads (no index to indexed) | Time (median) |
|---|---|---|
| Point lookup by OrderID | 4,431 to 11 | 202.8 ms to 16.0 ms |
| Revenue for one month | 4,431 to 35 | 70.3 ms to under 1 ms |
| Join Orders to OrderDetails for one customer | 16,801 to 304 | 4,680.7 ms to 3.0 ms |
| 100 most recent orders | 4,004 to 9 | 663.6 ms to under 1 ms |

Indexes do not help every query. Non-SARGable filters (`YEAR(col)`, `LIKE '%x'`) and low-selectivity filters (87% of rows) gain little, and inserting 100,000 rows took 61 s instead of 1.4 s because every row also goes into the non-clustered indexes. The report covers five execution-plan demos: scan vs seek, Key Lookup vs covering index, SARGability, selectivity and `LIKE`.

### Partitioning

![Partitioning performance](diagrams/fig5_partitioning_performance.png)

![DELETE vs SWITCH](diagrams/fig5_delete_vs_switch.png)

| Operation | Time | Log written |
|---|---:|---:|
| `DELETE` 2021 (398,072 rows) from the non-partitioned table | 8,648.9 ms | 112.03 MB |
| `SWITCH` partition to an archive table | 573.5 ms | 0 MB |
| `MERGE RANGE` | 78.3 ms | n/a |
| `SPLIT RANGE` | 0 ms | n/a |

Partitioning only helps queries that filter on the partition column (`OrderDate`). Without a date filter, every partition is read and there is no gain.

### Backup and recovery

![Backup chain](diagrams/RetailDB_backup_chain.png)

| Backup | Schedule | Kept for |
|---|---|---|
| Full | Sunday 01:00 | 4 weeks |
| Differential | Monday to Saturday 01:00 | 2 weeks |
| Transaction log | Every 15 minutes | 2 weeks |

- One stored procedure, `usp_BackupRetailDB`, takes every backup with `CHECKSUM` and `COMPRESSION`, and verifies it with `RESTORE VERIFYONLY`.
- Four SQL Server Agent jobs run the schedule and a cleanup of old backups.
- **Restore test:** an accidental `DELETE FROM Payments` (465,871 rows) was undone by building the restore sequence from `msdb`, restoring to a new database with `STOPAT`, checking with `DBCC CHECKDB` (0 errors) and copying the rows back.
- Compression saved 70 to 90% of backup size.

![Backup size and duration](diagrams/fig7_backup_size_duration.png)

## Repository structure

```
scripts/        Numbered T-SQL scripts, run in order
diagrams/       ERD, backup chain and performance charts
screenshots/    SSMS screenshots for each part of the project
report/         Full project report (PDF)
```

| Script | Purpose |
|---|---|
| `01_create_db.sql` | Create RetailDB |
| `02_tables.sql` | Tables and constraints |
| `03_seed_data.sql` | Generate about 2.8 million rows |
| `04_trigger.sql`, `04b_trigger_tests.sql` | Audit table, trigger and tests |
| `05_indexing_tests.sql`, `05b_index_plan_demos.sql`, `05c_index_median_results.sql` | Index measurements and plan demos |
| `06_partitioning.sql`, `06b_partition_maintenance.sql` | Partitioning, SWITCH, MERGE, SPLIT |
| `07_backup_setup.sql` | Recovery model and backup defaults |
| `08_backups.sql` | Backup procedure and first backup chain |
| `09_agent_jobs.sql` | SQL Server Agent jobs |
| `10_restore_test.sql` | Accident and point-in-time restore |
| `11_backup_report.sql` | Backup size and duration report |

## How to run

1. Install SQL Server 2025 (Developer edition works) and SQL Server Management Studio.
2. Create the folders the scripts use, for example `E:\SQLServer\...\DATA` and `E:\SQLBackups\RetailDB` with `FULL`, `DIFF` and `LOG` sub-folders. If your drive or paths differ, edit the paths in the scripts.
3. Open the scripts in SSMS and run them in numeric order (`01` to `11`). The data load in `03` takes a few minutes.
4. SQL Server Agent must be running for `09_agent_jobs.sql`.

Some scripts use `DBCC DROPCLEANBUFFERS` and change server settings, so run them on a test machine, not a production server.

## Tech

Microsoft SQL Server 2025 (Developer Edition), T-SQL, SQL Server Management Studio, SQL Server Agent.

## Team

- Noor Ullah
- Muhammad Ehsan
- Raja Abdurrehman Momin Satti

Course: Database Administration and Management, submitted to Ms. Mehwish Pervaiz, Bahria University Islamabad Campus.
