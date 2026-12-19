-- ============================================================================
-- MandiSentinel: 004_triggers_audit.sql
-- Purpose: JSONB audit trigger (trg_audit_price) and automated price spike
--          alert trigger (trg_price_spike) on core.daily_prices.
-- ============================================================================

-- 1. Trigger Function: Audit all INSERT/UPDATE/DELETE on core.daily_prices
-- Captures old_row and new_row as JSONB in ops.price_audit for full traceability.
CREATE OR REPLACE FUNCTION ops.fn_trg_audit_price()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO ops.price_audit (price_id, operation, old_row, new_row)
        VALUES (NEW.price_id, 'INSERT', NULL, to_jsonb(NEW));
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO ops.price_audit (price_id, operation, old_row, new_row)
        VALUES (NEW.price_id, 'UPDATE', to_jsonb(OLD), to_jsonb(NEW));
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO ops.price_audit (price_id, operation, old_row, new_row)
        VALUES (OLD.price_id, 'DELETE', to_jsonb(OLD), NULL);
        RETURN OLD;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_price ON core.daily_prices;
CREATE TRIGGER trg_audit_price
    AFTER INSERT OR UPDATE OR DELETE ON core.daily_prices
    FOR EACH ROW
    EXECUTE FUNCTION ops.fn_trg_audit_price();

-- 2. Trigger Function: Automated Price Spike / Crash Alerting
-- Evaluates the newly inserted/updated price against the 30-day rolling mean
-- and stddev; if |z_score| breaches core.config thresholds, inserts an alert.
CREATE OR REPLACE FUNCTION ops.fn_trg_price_spike()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_mean          NUMERIC;
    v_std           NUMERIC;
    v_z             NUMERIC;
    v_spike_th      NUMERIC;
    v_crash_th      NUMERIC;
    v_mandi_name    TEXT;
    v_comm_name     TEXT;
BEGIN
    SELECT
        MAX(CASE WHEN config_key = 'zscore_spike_threshold' THEN config_value END),
        MAX(CASE WHEN config_key = 'zscore_crash_threshold' THEN config_value END)
    INTO v_spike_th, v_crash_th
    FROM core.config;

    SELECT
        AVG(modal_price),
        STDDEV_SAMP(modal_price)
    INTO v_mean, v_std
    FROM core.daily_prices
    WHERE mandi_id = NEW.mandi_id
      AND commodity_id = NEW.commodity_id
      AND price_date BETWEEN NEW.price_date - INTERVAL '29 days' AND NEW.price_date;

    IF v_std IS NULL OR v_std = 0 THEN
        RETURN NEW;
    END IF;

    v_z := ROUND((NEW.modal_price - v_mean) / NULLIF(v_std, 0), 4);

    IF v_z >= v_spike_th OR v_z <= v_crash_th THEN
        SELECT mandi_name INTO v_mandi_name FROM core.mandis WHERE mandi_id = NEW.mandi_id;
        SELECT commodity_name INTO v_comm_name FROM core.commodities WHERE commodity_id = NEW.commodity_id;

        INSERT INTO ops.alerts (
            mandi_id, commodity_id, alert_date, alert_type,
            z_score, modal_price, message
        )
        VALUES (
            NEW.mandi_id,
            NEW.commodity_id,
            NEW.price_date,
            CASE WHEN v_z >= v_spike_th THEN 'PRICE_SPIKE' ELSE 'PRICE_CRASH' END,
            v_z,
            NEW.modal_price,
            FORMAT(
                '%s in %s: modal price %s (z-score %s)',
                v_comm_name, v_mandi_name, ROUND(NEW.modal_price, 2), ROUND(v_z, 2)
            )
        );
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_price_spike ON core.daily_prices;
CREATE TRIGGER trg_price_spike
    AFTER INSERT OR UPDATE OF modal_price ON core.daily_prices
    FOR EACH ROW
    EXECUTE FUNCTION ops.fn_trg_price_spike();
