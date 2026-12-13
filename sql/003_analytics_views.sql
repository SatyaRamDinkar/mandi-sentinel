-- ============================================================================
-- MandiSentinel: 003_analytics_views.sql
-- Purpose: Analytical views for z-score anomalies, gaps-and-islands regimes,
--          recursive-CTE shock contagion, and nightly materialized summary.
-- ============================================================================

-- 1. Rolling Z-Score Anomaly View
-- Computes 30-day rolling mean, standard deviation, and z-score per
-- mandi-commodity pair, flagging SPIKE, CRASH, or NORMAL using core.config.
CREATE OR REPLACE VIEW analytics.v_zscore_anomalies AS
WITH cfg AS (
    SELECT
        MAX(CASE WHEN config_key = 'zscore_spike_threshold' THEN config_value END) AS spike_th,
        MAX(CASE WHEN config_key = 'zscore_crash_threshold' THEN config_value END) AS crash_th
    FROM core.config
),
rolling_stats AS (
    SELECT
        dp.price_id,
        dp.mandi_id,
        m.mandi_name,
        dp.commodity_id,
        c.commodity_name,
        dp.price_date,
        dp.modal_price,
        dp.arrivals_tonnes,
        AVG(dp.modal_price) OVER (
            PARTITION BY dp.mandi_id, dp.commodity_id
            ORDER BY dp.price_date
            ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
        ) AS rolling_mean_30d,
        STDDEV_SAMP(dp.modal_price) OVER (
            PARTITION BY dp.mandi_id, dp.commodity_id
            ORDER BY dp.price_date
            ROWS BETWEEN 29 PRECEDING AND CURRENT ROW
        ) AS rolling_std_30d
    FROM core.daily_prices dp
    JOIN core.mandis m ON m.mandi_id = dp.mandi_id
    JOIN core.commodities c ON c.commodity_id = dp.commodity_id
)
SELECT
    rs.price_id,
    rs.mandi_id,
    rs.mandi_name,
    rs.commodity_id,
    rs.commodity_name,
    rs.price_date,
    rs.modal_price,
    rs.arrivals_tonnes,
    ROUND(rs.rolling_mean_30d, 2) AS rolling_mean_30d,
    ROUND(COALESCE(rs.rolling_std_30d, 0), 2) AS rolling_std_30d,
    ROUND(
        COALESCE(
            (rs.modal_price - rs.rolling_mean_30d) / NULLIF(rs.rolling_std_30d, 0),
            0
        ),
        4
    ) AS z_score,
    CASE
        WHEN COALESCE((rs.modal_price - rs.rolling_mean_30d) / NULLIF(rs.rolling_std_30d, 0), 0) >= cfg.spike_th
            THEN 'PRICE_SPIKE'
        WHEN COALESCE((rs.modal_price - rs.rolling_mean_30d) / NULLIF(rs.rolling_std_30d, 0), 0) <= cfg.crash_th
            THEN 'PRICE_CRASH'
        ELSE 'NORMAL'
    END AS anomaly_status
FROM rolling_stats rs
CROSS JOIN cfg;

-- 2. Gaps-and-Islands Regime Detection View
-- Classifies each day as BULL, BEAR, or STABLE based on z-score thresholds,
-- then groups consecutive identical days into sustained price regimes.
CREATE OR REPLACE VIEW analytics.v_regimes AS
WITH cfg AS (
    SELECT
        MAX(CASE WHEN config_key = 'regime_bull_z'   THEN config_value END) AS bull_z,
        MAX(CASE WHEN config_key = 'regime_bear_z'   THEN config_value END) AS bear_z,
        MAX(CASE WHEN config_key = 'regime_min_days' THEN config_value END) AS min_days
    FROM core.config
),
labeled_days AS (
    SELECT
        z.mandi_id,
        z.mandi_name,
        z.commodity_id,
        z.commodity_name,
        z.price_date,
        z.modal_price,
        z.z_score,
        CASE
            WHEN z.z_score >= cfg.bull_z THEN 'BULL'
            WHEN z.z_score <= cfg.bear_z THEN 'BEAR'
            ELSE 'STABLE'
        END AS daily_regime
    FROM analytics.v_zscore_anomalies z
    CROSS JOIN cfg
),
islands AS (
    SELECT
        ld.mandi_id,
        ld.mandi_name,
        ld.commodity_id,
        ld.commodity_name,
        ld.price_date,
        ld.modal_price,
        ld.z_score,
        ld.daily_regime,
        (
            ROW_NUMBER() OVER (PARTITION BY ld.mandi_id, ld.commodity_id ORDER BY ld.price_date)
            - ROW_NUMBER() OVER (PARTITION BY ld.mandi_id, ld.commodity_id, ld.daily_regime ORDER BY ld.price_date)
        ) AS island_grp
    FROM labeled_days ld
)
SELECT
    i.mandi_id,
    i.mandi_name,
    i.commodity_id,
    i.commodity_name,
    i.daily_regime AS regime_label,
    MIN(i.price_date) AS start_date,
    MAX(i.price_date) AS end_date,
    COUNT(*)::INTEGER AS duration_days,
    ROUND(AVG(i.modal_price), 2) AS avg_modal_price,
    ROUND(AVG(i.z_score), 4) AS avg_z_score
FROM islands i
CROSS JOIN cfg
GROUP BY
    i.mandi_id, i.mandi_name,
    i.commodity_id, i.commodity_name,
    i.daily_regime, i.island_grp, cfg.min_days
HAVING COUNT(*) >= cfg.min_days;

-- 3. Shock Contagion Graph View (Recursive CTE)
-- Walks core.mandi_routes up to contagion_max_hops with exponential decay
-- to test whether a price spike at a source mandi propagates to neighbors
-- within 1 to 3 days.
CREATE OR REPLACE VIEW analytics.v_contagion AS
WITH RECURSIVE cfg AS (
    SELECT
        MAX(CASE WHEN config_key = 'contagion_max_hops'     THEN config_value END)::INTEGER AS max_hops,
        MAX(CASE WHEN config_key = 'contagion_decay_factor' THEN config_value END) AS decay,
        MAX(CASE WHEN config_key = 'contagion_window_days'  THEN config_value END)::INTEGER AS win_days
    FROM core.config
),
source_spikes AS (
    SELECT
        z.mandi_id,
        z.mandi_name,
        z.commodity_id,
        z.commodity_name,
        z.price_date AS spike_date,
        z.z_score AS source_z_score
    FROM analytics.v_zscore_anomalies z
    WHERE z.anomaly_status = 'PRICE_SPIKE'
),
route_walk AS (
    -- Base case: 1-hop neighbors from a spiked mandi
    SELECT
        ss.mandi_id AS origin_mandi_id,
        ss.mandi_name AS origin_mandi_name,
        ss.commodity_id,
        ss.commodity_name,
        ss.spike_date,
        ss.source_z_score,
        r.target_mandi_id AS current_mandi_id,
        1 AS hop_count,
        ARRAY[ss.mandi_id, r.target_mandi_id] AS path_ids,
        ROUND(cfg.decay, 4) AS decay_weight
    FROM source_spikes ss
    JOIN core.mandi_routes r ON r.source_mandi_id = ss.mandi_id
    CROSS JOIN cfg

    UNION ALL

    -- Recursive step: walk to next reachable mandi without cycles
    SELECT
        rw.origin_mandi_id,
        rw.origin_mandi_name,
        rw.commodity_id,
        rw.commodity_name,
        rw.spike_date,
        rw.source_z_score,
        r.target_mandi_id AS current_mandi_id,
        rw.hop_count + 1 AS hop_count,
        rw.path_ids || r.target_mandi_id AS path_ids,
        ROUND(POWER(cfg.decay, rw.hop_count + 1), 4) AS decay_weight
    FROM route_walk rw
    JOIN core.mandi_routes r ON r.source_mandi_id = rw.current_mandi_id
    CROSS JOIN cfg
    WHERE rw.hop_count < cfg.max_hops
      AND NOT (r.target_mandi_id = ANY(rw.path_ids))
)
SELECT
    rw.origin_mandi_id,
    rw.origin_mandi_name,
    tm.mandi_id AS target_mandi_id,
    tm.mandi_name AS target_mandi_name,
    rw.commodity_id,
    rw.commodity_name,
    rw.spike_date,
    rw.hop_count,
    rw.source_z_score,
    rw.decay_weight,
    COALESCE(MAX(tz.z_score), 0) AS target_max_z_within_window,
    ROUND(
        rw.source_z_score * rw.decay_weight *
        CASE WHEN MAX(tz.z_score) >= 1.5 THEN 1.0 ELSE 0.25 END,
        4
    ) AS propagation_score,
    (MAX(tz.z_score) >= 1.5) AS contagion_confirmed
FROM route_walk rw
JOIN core.mandis tm ON tm.mandi_id = rw.current_mandi_id
CROSS JOIN cfg
LEFT JOIN analytics.v_zscore_anomalies tz
    ON tz.mandi_id = rw.current_mandi_id
   AND tz.commodity_id = rw.commodity_id
   AND tz.price_date BETWEEN rw.spike_date + 1 AND rw.spike_date + cfg.win_days
GROUP BY
    rw.origin_mandi_id, rw.origin_mandi_name,
    tm.mandi_id, tm.mandi_name,
    rw.commodity_id, rw.commodity_name,
    rw.spike_date, rw.hop_count, rw.source_z_score, rw.decay_weight;

-- 4. Nightly Materialized Daily Summary
-- Pre-aggregates latest prices, 60-day percentiles, and z-scores for fast
-- Streamlit dashboard rendering and API lookups.
CREATE MATERIALIZED VIEW IF NOT EXISTS analytics.mv_daily_summary AS
WITH pct_60d AS (
    SELECT
        dp.mandi_id,
        dp.commodity_id,
        dp.price_date,
        PERCENT_RANK() OVER (
            PARTITION BY dp.mandi_id, dp.commodity_id
            ORDER BY dp.modal_price
        ) AS price_percentile_all
    FROM core.daily_prices dp
    WHERE dp.price_date >= CURRENT_DATE - INTERVAL '60 days'
)
SELECT
    z.mandi_id,
    z.mandi_name,
    z.commodity_id,
    z.commodity_name,
    z.price_date,
    z.modal_price,
    z.arrivals_tonnes,
    z.rolling_mean_30d,
    z.z_score,
    z.anomaly_status,
    ROUND(COALESCE(p.price_percentile_all, 0.5)::NUMERIC, 4) AS pct_rank_60d
FROM analytics.v_zscore_anomalies z
LEFT JOIN pct_60d p
    ON p.mandi_id = z.mandi_id
   AND p.commodity_id = z.commodity_id
   AND p.price_date = z.price_date;

CREATE UNIQUE INDEX IF NOT EXISTS idx_mv_daily_summary_pk
    ON analytics.mv_daily_summary (mandi_id, commodity_id, price_date);

-- 5. Materialized View Refresh Procedure
-- Refreshes analytics.mv_daily_summary concurrently so dashboard reads
-- are never blocked during nightly updates.
CREATE OR REPLACE PROCEDURE analytics.sp_refresh_daily_summary()
LANGUAGE plpgsql
AS $$
BEGIN
    REFRESH MATERIALIZED VIEW CONCURRENTLY analytics.mv_daily_summary;
END;
$$;
