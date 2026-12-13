-- ============================================================================
-- MandiSentinel: 002_seed.sql
-- Purpose: Populate core.config, AP mandis, commodities, routes, and
--          180 days of seeded random-walk daily_prices with seasonal shocks.
-- ============================================================================

-- 1. Seed system configuration parameters (eliminates magic numbers)
INSERT INTO core.config (config_key, config_value, description) VALUES
    ('zscore_window_days',       30.0000, 'Rolling window in days for mean and stddev'),
    ('zscore_spike_threshold',    2.0000, 'Z-score threshold for PRICE_SPIKE alert'),
    ('zscore_crash_threshold',   -2.0000, 'Z-score threshold for PRICE_CRASH alert'),
    ('regime_bull_z',             1.0000, 'Minimum z-score to classify a day as BULL'),
    ('regime_bear_z',            -1.0000, 'Maximum z-score to classify a day as BEAR'),
    ('regime_min_days',           3.0000, 'Minimum consecutive days to form a regime'),
    ('contagion_max_hops',        3.0000, 'Maximum graph hops for shock contagion'),
    ('contagion_decay_factor',    0.6500, 'Propagation decay factor per hop'),
    ('contagion_window_days',     3.0000, 'Days within which neighbor spike confirms contagion'),
    ('hold_sell_lookback_days',  60.0000, 'Lookback window for 60-day price percentile'),
    ('hold_sell_high_pct',        0.7500, 'Percentile >= 75% favors SELL'),
    ('hold_sell_low_pct',         0.3000, 'Percentile <= 30% favors HOLD'),
    ('hold_horizon_days',         7.0000, 'Default holding horizon in days for storage loss'),
    ('backtest_horizon_days',     7.0000, 'Days ahead to evaluate Hold-or-Sell accuracy'),
    ('move_arbitrage_min_inr',  150.0000, 'Minimum net gain per quintal to recommend MOVE'),
    ('max_storage_loss_pct',      0.1000, 'Maximum acceptable storage loss fraction for HOLD')
ON CONFLICT (config_key) DO UPDATE
SET config_value = EXCLUDED.config_value,
    description  = EXCLUDED.description;

-- 2. Seed major Andhra Pradesh agricultural mandis
INSERT INTO core.mandis (mandi_name, district, state, latitude, longitude) VALUES
    ('Guntur',        'Guntur',         'Andhra Pradesh', 16.306652, 80.436540),
    ('Vijayawada',    'NTR',            'Andhra Pradesh', 16.506174, 80.648015),
    ('Kurnool',       'Kurnool',        'Andhra Pradesh', 15.828126, 78.037279),
    ('Rajahmundry',   'East Godavari',  'Andhra Pradesh', 17.000538, 81.804034),
    ('Tirupati',      'Tirupati',       'Andhra Pradesh', 13.628756, 79.419179),
    ('Anantapur',     'Anantapur',      'Andhra Pradesh', 14.681888, 77.600591),
    ('Nellore',       'SPSR Nellore',   'Andhra Pradesh', 14.442599, 79.986456),
    ('Visakhapatnam', 'Visakhapatnam',  'Andhra Pradesh', 17.686816, 83.218482)
ON CONFLICT (mandi_name) DO NOTHING;

-- 3. Seed key Andhra Pradesh agricultural commodities
INSERT INTO core.commodities (commodity_name, category, unit, storage_loss_rate_per_day, shelf_life_days) VALUES
    ('Chilli (Teja)',  'Spices',     'Quintal', 0.00150, 120),
    ('Turmeric',       'Spices',     'Quintal', 0.00100, 180),
    ('Tomato',         'Vegetables', 'Quintal', 0.03500, 10),
    ('Onion',          'Vegetables', 'Quintal', 0.01200, 45),
    ('Paddy (Sona)',   'Cereals',    'Quintal', 0.00080, 365),
    ('Cotton',         'Fibers',     'Quintal', 0.00050, 365)
ON CONFLICT (commodity_name) DO NOTHING;

-- 4. Seed directed mandi_routes (bidirectional major corridors)
INSERT INTO core.mandi_routes (source_mandi_id, target_mandi_id, distance_km, transport_cost_per_quintal, transit_hours)
SELECT s.mandi_id, t.mandi_id, r.dist, r.cost, r.hrs
FROM (VALUES
    ('Guntur',      'Vijayawada',    35.0,   75.0,  1.2),
    ('Vijayawada',  'Guntur',        35.0,   75.0,  1.2),
    ('Vijayawada',  'Rajahmundry',  160.0,  240.0,  3.5),
    ('Rajahmundry', 'Vijayawada',   160.0,  240.0,  3.5),
    ('Rajahmundry', 'Visakhapatnam',190.0,  280.0,  4.0),
    ('Visakhapatnam','Rajahmundry', 190.0,  280.0,  4.0),
    ('Guntur',      'Nellore',      245.0,  340.0,  4.8),
    ('Nellore',     'Guntur',       245.0,  340.0,  4.8),
    ('Nellore',     'Tirupati',     135.0,  210.0,  3.0),
    ('Tirupati',    'Nellore',      135.0,  210.0,  3.0),
    ('Kurnool',     'Anantapur',    145.0,  220.0,  3.2),
    ('Anantapur',   'Kurnool',      145.0,  220.0,  3.2),
    ('Kurnool',     'Guntur',       295.0,  410.0,  6.0),
    ('Guntur',      'Kurnool',      295.0,  410.0,  6.0),
    ('Anantapur',   'Tirupati',     250.0,  350.0,  5.0),
    ('Tirupati',    'Anantapur',    250.0,  350.0,  5.0)
) AS r(src, tgt, dist, cost, hrs)
JOIN core.mandis s ON s.mandi_name = r.src
JOIN core.mandis t ON t.mandi_name = r.tgt
ON CONFLICT (source_mandi_id, target_mandi_id) DO NOTHING;

-- 5. Generate 180 days of realistic daily_prices using generate_series
--    and a deterministic seeded random walk with seasonal shocks.
--    (Disclosed in README as synthetic seed data when Agmarknet is offline.)
DO $$
BEGIN
    -- Deterministic seed for reproducible portfolio results
    PERFORM setseed(0.42);

    INSERT INTO core.daily_prices (
        mandi_id, commodity_id, price_date,
        min_price, max_price, modal_price, arrivals_tonnes
    )
    WITH base_prices AS (
        SELECT
            m.mandi_id,
            c.commodity_id,
            CASE c.commodity_name
                WHEN 'Chilli (Teja)' THEN 16500.0
                WHEN 'Turmeric'      THEN 11200.0
                WHEN 'Tomato'        THEN 2400.0
                WHEN 'Onion'         THEN 2800.0
                WHEN 'Paddy (Sona)'  THEN 2350.0
                WHEN 'Cotton'        THEN 7100.0
            END AS base_modal,
            (m.mandi_id % 4) * 85.0 AS mandi_premium
        FROM core.mandis m
        CROSS JOIN core.commodities c
    ),
    days AS (
        SELECT generate_series(
            CURRENT_DATE - INTERVAL '179 days',
            CURRENT_DATE,
            INTERVAL '1 day'
        )::DATE AS price_date
    ),
    walk AS (
        SELECT
            bp.mandi_id,
            bp.commodity_id,
            d.price_date,
            -- Seasonal sine wave + seeded random noise + targeted shock events
            ROUND(
                GREATEST(
                    300.0,
                    (bp.base_modal + bp.mandi_premium)
                    * (1.0 + 0.12 * SIN(EXTRACT(DOY FROM d.price_date) * 2.0 * PI() / 90.0))
                    + SUM((random() - 0.5) * 140.0) OVER (
                        PARTITION BY bp.mandi_id, bp.commodity_id
                        ORDER BY d.price_date
                    )
                    -- Inject realistic price spike in Guntur/Vijayawada around 15 days ago
                    + CASE
                        WHEN bp.mandi_id IN (1, 2)
                             AND d.price_date BETWEEN CURRENT_DATE - 15 AND CURRENT_DATE - 12
                        THEN bp.base_modal * 0.28
                        ELSE 0.0
                      END
                )::NUMERIC,
                2
            ) AS modal_p
        FROM base_prices bp
        CROSS JOIN days d
    )
    SELECT
        w.mandi_id,
        w.commodity_id,
        w.price_date,
        ROUND((w.modal_p * 0.92)::NUMERIC, 2) AS min_price,
        ROUND((w.modal_p * 1.08)::NUMERIC, 2) AS max_price,
        w.modal_p AS modal_price,
        ROUND((25.0 + random() * 120.0)::NUMERIC, 2) AS arrivals_tonnes
    FROM walk w
    ON CONFLICT (mandi_id, commodity_id, price_date) DO NOTHING;
END $$;
