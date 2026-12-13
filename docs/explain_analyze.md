# EXPLAIN ANALYZE Report (Top 3 Heaviest Queries)

Run these commands after loading `001_schema.sql` through `006_backtest_proc.sql` to verify index usage on your PostgreSQL 16 instance:

## 1. Rolling Z-Score & 60-Day Percentile (`analytics.v_zscore_anomalies`)
```sql
EXPLAIN ANALYZE
SELECT mandi_name, commodity_name, price_date, z_score, anomaly_status
FROM analytics.v_zscore_anomalies
WHERE mandi_id = 1 AND commodity_id = 1
ORDER BY price_date DESC
LIMIT 30;
```
- **Expected Plan:** `Index Scan using idx_daily_prices_mandi_comm_date on daily_prices` feeding `WindowAgg`.

## 2. Recursive-CTE Shock Contagion (`analytics.v_contagion`)
```sql
EXPLAIN ANALYZE
SELECT * FROM api.fn_contagion_report('Guntur');
```
- **Expected Plan:** `Recursive Union` using `idx_mandi_routes_source` on `mandi_routes` joined with `idx_daily_prices_mandi_comm_date`.

## 3. Materialized Daily Summary Lookup (`analytics.mv_daily_summary`)
```sql
EXPLAIN ANALYZE
SELECT mandi_name, commodity_name, modal_price, pct_rank_60d, z_score
FROM analytics.mv_daily_summary
WHERE mandi_id = 1 AND commodity_id = 1
ORDER BY price_date DESC
LIMIT 1;
```
- **Expected Plan:** `Index Scan Backward using idx_mv_daily_summary_pk on mv_daily_summary`.
