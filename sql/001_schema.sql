-- ============================================================================
-- MandiSentinel: 001_schema.sql
-- Purpose: Core, Analytics, Ops, and API schemas, tables, constraints, and indexes.
-- Target: PostgreSQL 16
-- ============================================================================

-- Create dedicated schemas to separate raw data, analytical views,
-- operational logging/backtesting, and whitelisted API functions.
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS analytics;
CREATE SCHEMA IF NOT EXISTS ops;
CREATE SCHEMA IF NOT EXISTS api;

-- ============================================================================
-- 1. Configuration Table (Eliminates magic numbers across views & functions)
-- ============================================================================

-- Stores named system parameters for z-score thresholds, contagion decay,
-- transport/storage defaults, and backtest horizons.
CREATE TABLE IF NOT EXISTS core.config (
    config_key      TEXT PRIMARY KEY,
    config_value    NUMERIC(12, 4) NOT NULL,
    description     TEXT NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 2. Core Domain Tables
-- ============================================================================

-- Stores Andhra Pradesh agricultural market (mandi) master records
-- with geographic coordinates validated to standard lat/lng bounds.
CREATE TABLE IF NOT EXISTS core.mandis (
    mandi_id        SERIAL PRIMARY KEY,
    mandi_name      TEXT NOT NULL UNIQUE,
    district        TEXT NOT NULL,
    state           TEXT NOT NULL DEFAULT 'Andhra Pradesh',
    latitude        NUMERIC(9, 6) NOT NULL CHECK (latitude BETWEEN -90.0 AND 90.0),
    longitude       NUMERIC(9, 6) NOT NULL CHECK (longitude BETWEEN -180.0 AND 180.0),
    is_active       BOOLEAN NOT NULL DEFAULT TRUE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Stores agricultural commodity master records, including per-day
-- storage loss rates used in Hold-or-Sell net realization calculations.
CREATE TABLE IF NOT EXISTS core.commodities (
    commodity_id                SERIAL PRIMARY KEY,
    commodity_name              TEXT NOT NULL UNIQUE,
    category                    TEXT NOT NULL,
    unit                        TEXT NOT NULL DEFAULT 'Quintal',
    storage_loss_rate_per_day   NUMERIC(6, 5) NOT NULL CHECK (storage_loss_rate_per_day >= 0 AND storage_loss_rate_per_day <= 1),
    shelf_life_days             INTEGER NOT NULL CHECK (shelf_life_days > 0),
    created_at                  TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Stores daily mandi price quotes and arrival volumes.
-- Note: If row count exceeds 1 million, convert to RANGE partitioning by
-- YEAR(price_date) (e.g., PARTITION BY RANGE (price_date)) for partition pruning.
CREATE TABLE IF NOT EXISTS core.daily_prices (
    price_id            BIGSERIAL PRIMARY KEY,
    mandi_id            INTEGER NOT NULL REFERENCES core.mandis(mandi_id) ON DELETE RESTRICT,
    commodity_id        INTEGER NOT NULL REFERENCES core.commodities(commodity_id) ON DELETE RESTRICT,
    price_date          DATE NOT NULL,
    min_price           NUMERIC(12, 2) NOT NULL CHECK (min_price >= 0),
    max_price           NUMERIC(12, 2) NOT NULL CHECK (max_price >= 0),
    modal_price         NUMERIC(12, 2) NOT NULL CHECK (modal_price >= 0),
    arrivals_tonnes     NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (arrivals_tonnes >= 0),
    created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_price_bounds CHECK (max_price >= min_price AND modal_price BETWEEN min_price AND max_price),
    CONSTRAINT uq_daily_price_entry UNIQUE (mandi_id, commodity_id, price_date)
);

-- Composite B-tree index on (mandi_id, commodity_id, price_date) to accelerate
-- rolling window functions, time-series lookups, and backtest joins.
CREATE INDEX IF NOT EXISTS idx_daily_prices_mandi_comm_date
    ON core.daily_prices (mandi_id, commodity_id, price_date DESC);

-- Stores directed transport routes between mandis with distance and
-- per-quintal freight cost for Shock Contagion and MOVE advisory scoring.
CREATE TABLE IF NOT EXISTS core.mandi_routes (
    route_id                    SERIAL PRIMARY KEY,
    source_mandi_id             INTEGER NOT NULL REFERENCES core.mandis(mandi_id) ON DELETE CASCADE,
    target_mandi_id             INTEGER NOT NULL REFERENCES core.mandis(mandi_id) ON DELETE CASCADE,
    distance_km                 NUMERIC(8, 2) NOT NULL CHECK (distance_km > 0),
    transport_cost_per_quintal  NUMERIC(10, 2) NOT NULL CHECK (transport_cost_per_quintal >= 0),
    transit_hours               NUMERIC(6, 2) NOT NULL CHECK (transit_hours > 0),
    created_at                  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_distinct_mandis CHECK (source_mandi_id <> target_mandi_id),
    CONSTRAINT uq_mandi_route UNIQUE (source_mandi_id, target_mandi_id)
);

-- Index on source_mandi_id to speed up recursive CTE graph traversal.
CREATE INDEX IF NOT EXISTS idx_mandi_routes_source
    ON core.mandi_routes (source_mandi_id, target_mandi_id);

-- ============================================================================
-- 3. Operational & Audit Tables
-- ============================================================================

-- Stores automated price spike, crash, and contagion alerts generated by triggers.
CREATE TABLE IF NOT EXISTS ops.alerts (
    alert_id        BIGSERIAL PRIMARY KEY,
    mandi_id        INTEGER NOT NULL REFERENCES core.mandis(mandi_id) ON DELETE CASCADE,
    commodity_id    INTEGER NOT NULL REFERENCES core.commodities(commodity_id) ON DELETE CASCADE,
    alert_date      DATE NOT NULL,
    alert_type      TEXT NOT NULL CHECK (alert_type IN ('PRICE_SPIKE', 'PRICE_CRASH', 'CONTAGION_WARNING')),
    z_score         NUMERIC(8, 4),
    modal_price     NUMERIC(12, 2) NOT NULL CHECK (modal_price >= 0),
    message         TEXT NOT NULL,
    acknowledged    BOOLEAN NOT NULL DEFAULT FALSE,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ops_alerts_date
    ON ops.alerts (alert_date DESC, acknowledged);

-- Stores immutable JSONB audit trail of all INSERT, UPDATE, and DELETE
-- operations on core.daily_prices.
CREATE TABLE IF NOT EXISTS ops.price_audit (
    audit_id        BIGSERIAL PRIMARY KEY,
    price_id        BIGINT NOT NULL,
    operation       TEXT NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    old_row         JSONB,
    new_row         JSONB,
    changed_by      TEXT NOT NULL DEFAULT CURRENT_USER,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ops_price_audit_price_id
    ON ops.price_audit (price_id, created_at DESC);

-- Stores historical replay results from the Self-Backtesting Advisor,
-- comparing recommended actions against actual prices 7 days later.
CREATE TABLE IF NOT EXISTS ops.advice_backtest (
    backtest_id             BIGSERIAL PRIMARY KEY,
    mandi_id                INTEGER NOT NULL REFERENCES core.mandis(mandi_id) ON DELETE CASCADE,
    commodity_id            INTEGER NOT NULL REFERENCES core.commodities(commodity_id) ON DELETE CASCADE,
    advice_date             DATE NOT NULL,
    action_recommended      TEXT NOT NULL CHECK (action_recommended IN ('SELL', 'HOLD', 'MOVE')),
    price_on_advice_date    NUMERIC(12, 2) NOT NULL CHECK (price_on_advice_date >= 0),
    price_7d_later          NUMERIC(12, 2) NOT NULL CHECK (price_7d_later >= 0),
    was_correct             BOOLEAN NOT NULL,
    return_pct              NUMERIC(8, 4),
    created_at              TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_backtest_entry UNIQUE (mandi_id, commodity_id, advice_date)
);

CREATE INDEX IF NOT EXISTS idx_ops_backtest_date
    ON ops.advice_backtest (advice_date DESC, action_recommended);
