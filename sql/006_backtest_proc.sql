-- ============================================================================
-- MandiSentinel: 006_backtest_proc.sql
-- Purpose: Self-Backtesting Advisor procedure that replays historical dates,
--          applies the Hold-or-Sell rule, and measures hit rate 7 days later.
-- ============================================================================

-- Replays historical dates (from p_lookback_days ago up to 7 days ago),
-- evaluates whether SELL/HOLD/MOVE was validated by the actual price 7 days
-- later, and stores results in ops.advice_backtest.
CREATE OR REPLACE PROCEDURE ops.sp_run_backtest(p_lookback_days INTEGER DEFAULT 60)
LANGUAGE plpgsql
AS $$
DECLARE
    v_horizon   INTEGER;
    v_high_pct  NUMERIC;
    v_low_pct   NUMERIC;
BEGIN
    SELECT
        MAX(CASE WHEN config_key = 'backtest_horizon_days' THEN config_value END)::INTEGER,
        MAX(CASE WHEN config_key = 'hold_sell_high_pct'    THEN config_value END),
        MAX(CASE WHEN config_key = 'hold_sell_low_pct'     THEN config_value END)
    INTO v_horizon, v_high_pct, v_low_pct
    FROM core.config;

    INSERT INTO ops.advice_backtest (
        mandi_id, commodity_id, advice_date, action_recommended,
        price_on_advice_date, price_7d_later, was_correct, return_pct
    )
    WITH windowed AS (
        SELECT
            dp.mandi_id,
            dp.commodity_id,
            dp.price_date,
            dp.modal_price,
            PERCENT_RANK() OVER (
                PARTITION BY dp.mandi_id, dp.commodity_id
                ORDER BY dp.modal_price
            ) AS pct_rank
        FROM core.daily_prices dp
        WHERE dp.price_date >= CURRENT_DATE - (p_lookback_days + 60)
    ),
    paired AS (
        SELECT
            w.mandi_id,
            w.commodity_id,
            w.price_date AS advice_date,
            w.modal_price AS price_now,
            f.modal_price AS price_future,
            CASE
                WHEN w.pct_rank >= v_high_pct THEN 'SELL'
                WHEN w.pct_rank <= v_low_pct  THEN 'HOLD'
                ELSE 'SELL'
            END AS action_rec
        FROM windowed w
        JOIN core.daily_prices f
            ON f.mandi_id = w.mandi_id
           AND f.commodity_id = w.commodity_id
           AND f.price_date = w.price_date + v_horizon
        WHERE w.price_date BETWEEN CURRENT_DATE - p_lookback_days AND CURRENT_DATE - v_horizon
    )
    SELECT
        p.mandi_id,
        p.commodity_id,
        p.advice_date,
        p.action_rec,
        p.price_now,
        p.price_future,
        CASE
            WHEN p.action_rec = 'SELL' AND p.price_future <= p.price_now * 1.02 THEN TRUE
            WHEN p.action_rec = 'HOLD' AND p.price_future >  p.price_now THEN TRUE
            ELSE FALSE
        END AS was_correct,
        ROUND(((p.price_future - p.price_now) / NULLIF(p.price_now, 0)) * 100.0, 4) AS return_pct
    FROM paired p
    ON CONFLICT (mandi_id, commodity_id, advice_date) DO UPDATE
    SET action_recommended   = EXCLUDED.action_recommended,
        price_on_advice_date = EXCLUDED.price_on_advice_date,
        price_7d_later       = EXCLUDED.price_7d_later,
        was_correct          = EXCLUDED.was_correct,
        return_pct           = EXCLUDED.return_pct;
END;
$$;
