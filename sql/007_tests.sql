-- ============================================================================
-- MandiSentinel: 007_tests.sql
-- Purpose: 32 plain SQL assertions testing schema, constraints, seed data,
--          analytics views, triggers, API functions, and backtest procedure.
-- ============================================================================

DO $$
DECLARE
    v_cnt           INTEGER;
    v_action        TEXT;
    v_regime        TEXT;
    v_audit_cnt     INTEGER;
    v_alert_cnt     INTEGER;
BEGIN
    -- Test 1-4: Verify all 4 schemas exist
    ASSERT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'core'),      'T01: core schema missing';
    ASSERT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'analytics'), 'T02: analytics schema missing';
    ASSERT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'ops'),       'T03: ops schema missing';
    ASSERT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'api'),       'T04: api schema missing';

    -- Test 5-8: Verify seed counts
    SELECT COUNT(*) INTO v_cnt FROM core.config;
    ASSERT v_cnt >= 14, 'T05: core.config should have >= 14 keys';

    SELECT COUNT(*) INTO v_cnt FROM core.mandis;
    ASSERT v_cnt = 8, 'T06: core.mandis should have 8 AP mandis';

    SELECT COUNT(*) INTO v_cnt FROM core.commodities;
    ASSERT v_cnt = 6, 'T07: core.commodities should have 6 commodities';

    SELECT COUNT(*) INTO v_cnt FROM core.mandi_routes;
    ASSERT v_cnt >= 16, 'T08: core.mandi_routes should have >= 16 directed routes';

    -- Test 9: Verify 180 days of seeded daily_prices (8 * 6 * 180 = 8640)
    SELECT COUNT(*) INTO v_cnt FROM core.daily_prices;
    ASSERT v_cnt >= 8640, 'T09: core.daily_prices should have >= 8640 rows';

    -- Test 10-12: Verify CHECK constraints reject invalid data
    BEGIN
        INSERT INTO core.mandis (mandi_name, district, latitude, longitude)
        VALUES ('InvalidLat', 'Test', 95.0, 80.0);
        ASSERT FALSE, 'T10: latitude > 90 should fail';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO core.daily_prices (mandi_id, commodity_id, price_date, min_price, max_price, modal_price)
        VALUES (1, 1, CURRENT_DATE + 10, -10.0, 100.0, 50.0);
        ASSERT FALSE, 'T11: negative min_price should fail';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO core.mandi_routes (source_mandi_id, target_mandi_id, distance_km, transport_cost_per_quintal, transit_hours)
        VALUES (1, 1, 10.0, 50.0, 1.0);
        ASSERT FALSE, 'T12: self-loop route should fail';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    -- Test 13-16: Verify analytics views return valid rows
    SELECT COUNT(*) INTO v_cnt FROM analytics.v_zscore_anomalies;
    ASSERT v_cnt >= 8640, 'T13: v_zscore_anomalies should have >= 8640 rows';

    SELECT COUNT(*) INTO v_cnt FROM analytics.v_regimes;
    ASSERT v_cnt > 0, 'T14: v_regimes should detect >= 1 sustained regime';

    SELECT COUNT(*) INTO v_cnt FROM analytics.v_contagion;
    ASSERT v_cnt > 0, 'T15: v_contagion should detect >= 1 contagion path';

    REFRESH MATERIALIZED VIEW analytics.mv_daily_summary;
    SELECT COUNT(*) INTO v_cnt FROM analytics.mv_daily_summary;
    ASSERT v_cnt >= 8640, 'T16: mv_daily_summary should have >= 8640 rows';

    -- Test 17-21: Verify api.fn_sell_advice
    SELECT action_recommended INTO v_action
    FROM api.fn_sell_advice('Guntur', 'Chilli (Teja)', 1000.0);
    ASSERT v_action IN ('SELL', 'HOLD', 'MOVE'), 'T17: fn_sell_advice must return SELL, HOLD, or MOVE';

    BEGIN
        PERFORM * FROM api.fn_sell_advice('Guntur', 'Chilli (Teja)', -50.0);
        ASSERT FALSE, 'T18: negative lot_kg should raise exception';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;

    BEGIN
        PERFORM * FROM api.fn_sell_advice('NonExistentMandi', 'Chilli (Teja)', 500.0);
        ASSERT FALSE, 'T19: unknown mandi should raise exception';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;

    BEGIN
        PERFORM * FROM api.fn_sell_advice('Guntur', 'UnknownCrop', 500.0);
        ASSERT FALSE, 'T20: unknown commodity should raise exception';
    EXCEPTION WHEN raise_exception THEN NULL;
    END;

    -- Test 21: Verify lot_quintals conversion (1000 kg = 10 quintals)
    SELECT COUNT(*) INTO v_cnt
    FROM api.fn_sell_advice('Vijayawada', 'Tomato', 1000.0)
    WHERE lot_quintals = 10.0;
    ASSERT v_cnt = 1, 'T21: 1000 kg should equal 10.0 quintals';

    -- Test 22-23: Verify api.fn_contagion_report & api.fn_regime
    SELECT COUNT(*) INTO v_cnt FROM api.fn_contagion_report('Guntur');
    ASSERT v_cnt >= 0, 'T22: fn_contagion_report should execute cleanly';

    SELECT regime_label INTO v_regime
    FROM api.fn_regime('Guntur', 'Chilli (Teja)')
    LIMIT 1;
    ASSERT v_regime IN ('BULL', 'BEAR', 'STABLE'), 'T23: fn_regime must return BULL, BEAR, or STABLE';

    -- Test 24-27: Verify triggers (trg_audit_price & trg_price_spike)
    SELECT COUNT(*) INTO v_audit_cnt FROM ops.price_audit;
    SELECT COUNT(*) INTO v_alert_cnt FROM ops.alerts;

    INSERT INTO core.daily_prices (mandi_id, commodity_id, price_date, min_price, max_price, modal_price, arrivals_tonnes)
    VALUES (1, 1, CURRENT_DATE + 1, 25000.0, 35000.0, 32000.0, 40.0);

    ASSERT (SELECT COUNT(*) FROM ops.price_audit) = v_audit_cnt + 1, 'T24: trg_audit_price should log INSERT';
    ASSERT (SELECT COUNT(*) FROM ops.alerts) >= v_alert_cnt + 1,     'T25: trg_price_spike should log PRICE_SPIKE alert';

    UPDATE core.daily_prices SET modal_price = 32500.0
    WHERE mandi_id = 1 AND commodity_id = 1 AND price_date = CURRENT_DATE + 1;
    ASSERT (SELECT COUNT(*) FROM ops.price_audit) = v_audit_cnt + 2, 'T26: trg_audit_price should log UPDATE';

    DELETE FROM core.daily_prices
    WHERE mandi_id = 1 AND commodity_id = 1 AND price_date = CURRENT_DATE + 1;
    ASSERT (SELECT COUNT(*) FROM ops.price_audit) = v_audit_cnt + 3, 'T27: trg_audit_price should log DELETE';

    -- Test 28-32: Verify Self-Backtesting Advisor procedure
    CALL ops.sp_run_backtest(60);

    SELECT COUNT(*) INTO v_cnt FROM ops.advice_backtest;
    ASSERT v_cnt > 0, 'T28: ops.advice_backtest should be populated';

    SELECT COUNT(*) INTO v_cnt FROM ops.advice_backtest WHERE action_recommended NOT IN ('SELL', 'HOLD', 'MOVE');
    ASSERT v_cnt = 0, 'T29: all backtest actions must be valid';

    SELECT COUNT(*) INTO v_cnt FROM ops.advice_backtest WHERE price_on_advice_date < 0 OR price_7d_later < 0;
    ASSERT v_cnt = 0, 'T30: all backtest prices must be non-negative';

    SELECT COUNT(*) INTO v_cnt FROM ops.advice_backtest WHERE was_correct IS NULL;
    ASSERT v_cnt = 0, 'T31: was_correct must never be NULL';

    ASSERT (
        SELECT ROUND(AVG(CASE WHEN was_correct THEN 1.0 ELSE 0.0 END) * 100.0, 2)
        FROM ops.advice_backtest
    ) BETWEEN 0.0 AND 100.0, 'T32: backtest accuracy must be between 0 and 100%';

    RAISE NOTICE 'ALL 32 MANDISENTINEL SQL TESTS PASSED!';
END $$;

-- ============================================================================
-- v2 Edge-Case & New-Feature Assertions (Tests 33-42)
-- ============================================================================
DO $$
DECLARE
    v_cnt   INTEGER;
    v_z     NUMERIC;
BEGIN
    -- Test 33: Config keys for v2 (move_arbitrage_min_inr, max_storage_loss_pct)
    SELECT COUNT(*) INTO v_cnt
    FROM core.config
    WHERE config_key IN ('move_arbitrage_min_inr', 'max_storage_loss_pct');
    ASSERT v_cnt = 2, 'T33: v2 config keys missing';

    -- Test 34: Materialized view refresh procedure executes cleanly
    CALL analytics.sp_refresh_daily_summary();
    ASSERT TRUE, 'T34: sp_refresh_daily_summary executed';

    -- Test 35: api.fn_backtest_summary returns rows
    SELECT COUNT(*) INTO v_cnt FROM api.fn_backtest_summary();
    ASSERT v_cnt > 0, 'T35: fn_backtest_summary should return >= 1 row';

    -- Test 36: Zero arrivals_tonnes is allowed by CHECK constraint
    INSERT INTO core.daily_prices (mandi_id, commodity_id, price_date, min_price, max_price, modal_price, arrivals_tonnes)
    VALUES (1, 2, CURRENT_DATE + 2, 10000.0, 12000.0, 11000.0, 0.0);
    DELETE FROM core.daily_prices WHERE mandi_id = 1 AND commodity_id = 2 AND price_date = CURRENT_DATE + 2;
    ASSERT TRUE, 'T36: zero arrivals_tonnes accepted';

    -- Test 37: NULL modal_price is rejected by NOT NULL constraint
    BEGIN
        INSERT INTO core.daily_prices (mandi_id, commodity_id, price_date, min_price, max_price, modal_price)
        VALUES (1, 2, CURRENT_DATE + 3, 100.0, 200.0, NULL);
        ASSERT FALSE, 'T37: NULL modal_price should fail';
    EXCEPTION WHEN not_null_violation THEN NULL;
    END;

    -- Test 38: Division-by-zero in z-score when stddev is 0 returns 0 (not NULL/error)
    SELECT z_score INTO v_z
    FROM analytics.v_zscore_anomalies
    ORDER BY price_date ASC
    LIMIT 1;
    ASSERT v_z IS NOT NULL, 'T38: z_score must never be NULL on single-row window';

    -- Test 39: Missing routes (isolated mandi) still returns valid SELL/HOLD in fn_sell_advice
    INSERT INTO core.mandis (mandi_name, district, latitude, longitude)
    VALUES ('IsolatedMandi', 'TestDist', 15.0, 79.0);
    INSERT INTO core.daily_prices (mandi_id, commodity_id, price_date, min_price, max_price, modal_price)
    SELECT mandi_id, 1, CURRENT_DATE, 15000.0, 17000.0, 16000.0
    FROM core.mandis WHERE mandi_name = 'IsolatedMandi';

    SELECT COUNT(*) INTO v_cnt
    FROM api.fn_sell_advice('IsolatedMandi', 'Chilli (Teja)', 500.0)
    WHERE action_recommended IN ('SELL', 'HOLD');
    ASSERT v_cnt = 1, 'T39: isolated mandi without routes should return SELL or HOLD';

    DELETE FROM core.daily_prices WHERE mandi_id = (SELECT mandi_id FROM core.mandis WHERE mandi_name = 'IsolatedMandi');
    DELETE FROM core.mandis WHERE mandi_name = 'IsolatedMandi';

    -- Test 40: Empty backtest window (0 days) executes without error
    CALL ops.sp_run_backtest(0);
    ASSERT TRUE, 'T40: empty backtest window handled cleanly';

    -- Test 41: No NULLs in mv_daily_summary.pct_rank_60d
    SELECT COUNT(*) INTO v_cnt FROM analytics.mv_daily_summary WHERE pct_rank_60d IS NULL;
    ASSERT v_cnt = 0, 'T41: pct_rank_60d must never be NULL';

    -- Test 42: No NULLs in v_contagion.propagation_score
    SELECT COUNT(*) INTO v_cnt FROM analytics.v_contagion WHERE propagation_score IS NULL;
    ASSERT v_cnt = 0, 'T42: propagation_score must never be NULL';

    RAISE NOTICE 'ALL 42 MANDISENTINEL v2 SQL TESTS PASSED!';
END $$;
