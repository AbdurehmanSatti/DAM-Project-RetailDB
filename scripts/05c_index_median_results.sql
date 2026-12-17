WITH s AS (
    SELECT Phase, TestCode, MAX(Description) AS Description,
           MIN(ElapsedMs) AS BestMs, AVG(LogicalReads) AS Reads
    FROM perf.Results GROUP BY Phase, TestCode),
m AS (
    SELECT DISTINCT Phase, TestCode,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY ElapsedMs)
               OVER (PARTITION BY Phase, TestCode) AS MedianMs
    FROM perf.Results)
SELECT n.TestCode, n.Description,
       n.Reads AS Reads_NoIndex, x.Reads AS Reads_Indexed,
       CAST(100.0*(n.Reads-x.Reads)/NULLIF(n.Reads,0) AS DECIMAL(6,1)) AS ReadsSavedPct,
       CAST(mn.MedianMs AS DECIMAL(10,1)) AS MedianMs_NoIndex,
       CAST(mx.MedianMs AS DECIMAL(10,1)) AS MedianMs_Indexed,
       CAST(n.BestMs AS DECIMAL(10,1))    AS BestMs_NoIndex,
       CAST(x.BestMs AS DECIMAL(10,1))    AS BestMs_Indexed,
       CAST(100.0*(n.BestMs-x.BestMs)/NULLIF(n.BestMs,0) AS DECIMAL(6,1)) AS BestTimeSavedPct
FROM s n
JOIN s x  ON x.TestCode = n.TestCode AND n.Phase = '1-NoIndex' AND x.Phase = '2-Indexed'
JOIN m mn ON mn.TestCode = n.TestCode AND mn.Phase = n.Phase
JOIN m mx ON mx.TestCode = x.TestCode AND mx.Phase = x.Phase
ORDER BY n.TestCode;