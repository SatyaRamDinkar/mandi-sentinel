-- ============================================================================
-- MandiSentinel: 005_api_functions.sql
-- Purpose: Whitelisted api.* stored functions called by Python & Gemini Flash.
-- ============================================================================

-- 1. Hold-or-Sell Advisory Function
-- Compares today's modal price at the farmer's mandi against the 60-day
-- percentile and reachable neighbor mandis (net of transport & storage loss),
-- returning SELL, HOLD, or MOVE with exact financial metrics.
CREATE OR REPLACE FUNCTION api.fn_sell_advice(
    p_mandi     TEXT,
    p_commodity TEXT,
    p_lot_kg    NUMERIC DEFAULT 1000.0
)
RETURNS TABLE (
    action_recommended  TEXT,
    mandi_name          TEXT,
    commodity_name      TEXT,
    lot_quintals        NUMERIC,
    local_modal_price   NUMERIC,
    local_pct_60d       NUMERIC,
    best_target_mandi   TEXT,
    net_gain_per_qtl    NUMERIC,
    total_lot_value_inr NUMERIC,
    reason_code         TEXT
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_mandi_id      INTEGER;
    v_comm_id       INTEGER;
    v_loss_rate     NUMERIC;
    v_horizon_days  NUMERIC;
    v_high_pct      NUMERIC;
    v_low_pct       NUMERIC;
    v_move_min_inr  NUMERIC;
    v_max_loss_pct  NUMERIC;
    v_lot_qtls      NUMERIC;
    v_local_price   NUMERIC;
    v_local_pct     NUMERIC;
    v_best_mandi    TEXT;
    v_best_net_gain NUMERIC := 0;
BEGIN
    IF p_lot_kg IS NULL OR p_lot_kg <= 0 THEN
        RAISE EXCEPTION 'p_lot_kg must be positive';
    END IF;

    v_lot_qtls := ROUND(p_lot_kg / 100.0, 4);

    SELECT mandi_id INTO v_mandi_id FROM core.mandis WHERE core.mandis.mandi_name = p_mandi;
    IF v_mandi_id IS NULL THEN
        RAISE EXCEPTION 'Unknown mandi: %', p_mandi;
    END IF;

    SELECT commodity_id, storage_loss_rate_per_day
    INTO v_comm_id, v_loss_rate
    FROM core.commodities
    WHERE core.commodities.commodity_name = p_commodity;
    IF v_comm_id IS NULL THEN
        RAISE EXCEPTION 'Unknown commodity: %', p_commodity;
    END IF;

    SELECT
        MAX(CASE WHEN config_key = 'hold_horizon_days'       THEN config_value END),
        MAX(CASE WHEN config_key = 'hold_sell_high_pct'      THEN config_value END),
        MAX(CASE WHEN config_key = 'hold_sell_low_pct'       THEN config_value END),
        MAX(CASE WHEN config_key = 'move_arbitrage_min_inr'  THEN config_value END),
        MAX(CASE WHEN config_key = 'max_storage_loss_pct'    THEN config_value END)
    INTO v_horizon_days, v_high_pct, v_low_pct, v_move_min_inr, v_max_loss_pct
    FROM core.config;

    -- Latest local price & 60-day percentile
    SELECT dp.modal_price
    INTO v_local_price
    FROM core.daily_prices dp
    WHERE dp.mandi_id = v_mandi_id AND dp.commodity_id = v_comm_id
    ORDER BY dp.price_date DESC
    LIMIT 1;

    SELECT COALESCE(
        (
            SELECT PERCENT_RANK() OVER (ORDER BY dp.modal_price)
            FROM core.daily_prices dp
            WHERE dp.mandi_id = v_mandi_id
              AND dp.commodity_id = v_comm_id
              AND dp.price_date >= CURRENT_DATE - INTERVAL '60 days'
            ORDER BY dp.price_date DESC
            LIMIT 1
        ),
        0.5
    ) INTO v_local_pct;

    -- Evaluate reachable neighbor mandis: neighbor_price - transport - 1-day storage loss
    SELECT
        tm.mandi_name,
        ROUND(
            (np.modal_price - r.transport_cost_per_quintal - (np.modal_price * v_loss_rate))
            - v_local_price,
            2
        ) AS net_gain
    INTO v_best_mandi, v_best_net_gain
    FROM core.mandi_routes r
    JOIN core.mandis tm ON tm.mandi_id = r.target_mandi_id
    JOIN LATERAL (
        SELECT dp.modal_price
        FROM core.daily_prices dp
        WHERE dp.mandi_id = r.target_mandi_id
          AND dp.commodity_id = v_comm_id
        ORDER BY dp.price_date DESC
        LIMIT 1
    ) np ON TRUE
    WHERE r.source_mandi_id = v_mandi_id
    ORDER BY net_gain DESC
    LIMIT 1;

    v_best_net_gain := COALESCE(v_best_net_gain, 0);

    IF v_best_net_gain > v_move_min_inr THEN
        RETURN QUERY SELECT
            'MOVE'::TEXT, p_mandi, p_commodity, v_lot_qtls,
            v_local_price, ROUND(v_local_pct, 4), v_best_mandi,
            v_best_net_gain,
            ROUND((v_local_price + v_best_net_gain) * v_lot_qtls, 2),
            'NEIGHBOR_ARBITRAGE'::TEXT;
    ELSIF v_local_pct >= v_high_pct THEN
        RETURN QUERY SELECT
            'SELL'::TEXT, p_mandi, p_commodity, v_lot_qtls,
            v_local_price, ROUND(v_local_pct, 4), p_mandi,
            0.00::NUMERIC,
            ROUND(v_local_price * v_lot_qtls, 2),
            'HIGH_60D_PERCENTILE'::TEXT;
    ELSIF v_local_pct <= v_low_pct AND (v_loss_rate * v_horizon_days) < v_max_loss_pct THEN
        RETURN QUERY SELECT
            'HOLD'::TEXT, p_mandi, p_commodity, v_lot_qtls,
            v_local_price, ROUND(v_local_pct, 4), p_mandi,
            0.00::NUMERIC,
            ROUND(v_local_price * (1.0 - v_loss_rate * v_horizon_days) * v_lot_qtls, 2),
            'LOW_60D_PERCENTILE_STABLE_STORAGE'::TEXT;
    ELSE
        RETURN QUERY SELECT
            'SELL'::TEXT, p_mandi, p_commodity, v_lot_qtls,
            v_local_price, ROUND(v_local_pct, 4), p_mandi,
            0.00::NUMERIC,
            ROUND(v_local_price * v_lot_qtls, 2),
            'PERISHABLE_OR_NEUTRAL_SELL'::TEXT;
    END IF;
END;
$$;

-- 2. Contagion Report Function
-- Returns recent shock contagion paths originating from a given mandi.
CREATE OR REPLACE FUNCTION api.fn_contagion_report(p_mandi TEXT)
RETURNS TABLE (
    origin_mandi        TEXT,
    target_mandi        TEXT,
    commodity_name      TEXT,
    spike_date          DATE,
    hop_count           INTEGER,
    propagation_score   NUMERIC,
    contagion_confirmed BOOLEAN
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        vc.origin_mandi_name,
        vc.target_mandi_name,
        vc.commodity_name,
        vc.spike_date,
        vc.hop_count,
        vc.propagation_score,
        vc.contagion_confirmed
    FROM analytics.v_contagion vc
    WHERE vc.origin_mandi_name = p_mandi
    ORDER BY vc.spike_date DESC, vc.propagation_score DESC
    LIMIT 20;
$$;

-- 3. Regime Report Function
-- Returns the latest sustained price regime (BULL, BEAR, STABLE) for a
-- mandi-commodity pair.
CREATE OR REPLACE FUNCTION api.fn_regime(
    p_mandi     TEXT,
    p_commodity TEXT
)
RETURNS TABLE (
    mandi_name      TEXT,
    commodity_name  TEXT,
    regime_label    TEXT,
    start_date      DATE,
    end_date        DATE,
    duration_days   INTEGER,
    avg_modal_price NUMERIC,
    avg_z_score     NUMERIC
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        vr.mandi_name,
        vr.commodity_name,
        vr.regime_label,
        vr.start_date,
        vr.end_date,
        vr.duration_days,
        vr.avg_modal_price,
        vr.avg_z_score
    FROM analytics.v_regimes vr
    WHERE vr.mandi_name = p_mandi
      AND vr.commodity_name = p_commodity
    ORDER BY vr.end_date DESC
    LIMIT 5;
$$;

-- 4. Backtest Summary Function
-- Returns aggregated hit-rate and 7-day return metrics from ops.advice_backtest
-- grouped by recommended action.
CREATE OR REPLACE FUNCTION api.fn_backtest_summary()
RETURNS TABLE (
    action_recommended  TEXT,
    total_signals       BIGINT,
    correct_signals     BIGINT,
    hit_rate_pct        NUMERIC,
    avg_7d_return_pct   NUMERIC
)
LANGUAGE sql
STABLE
AS $$
    SELECT
        ab.action_recommended,
        COUNT(*) AS total_signals,
        SUM(CASE WHEN ab.was_correct THEN 1 ELSE 0 END) AS correct_signals,
        ROUND(
            COALESCE(
                AVG(CASE WHEN ab.was_correct THEN 1.0 ELSE 0.0 END) * 100.0,
                0.0
            ),
            2
        ) AS hit_rate_pct,
        ROUND(COALESCE(AVG(ab.return_pct), 0.0), 2) AS avg_7d_return_pct
    FROM ops.advice_backtest ab
    GROUP BY ab.action_recommended
    ORDER BY ab.action_recommended;
$$;
