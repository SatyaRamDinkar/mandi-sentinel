# MandiSentinel 🌾

**An SQL-native early-warning and sell-advisory engine for Andhra Pradesh agricultural mandis.**

## Problem Statement
Farmers in Andhra Pradesh typically sell produce at their nearest mandi without knowing whether a neighboring mandi pays more after transport and storage loss, and they rarely receive early warnings of price shocks or sustained market regimes.

## Architecture
At least **85% of the analytical logic lives inside PostgreSQL 16**. Python is used only for bulk `COPY` loading, calling whitelisted `api.*` stored functions, narrating JSON outputs via **Gemini Flash** (free tier), and serving a thin **Streamlit** UI.

```text
+-------------------------------------------------------------------+
|                        PostgreSQL 16 (Free Tier)                  |
|  core:      mandis, commodities, daily_prices, mandi_routes       |
|  analytics: v_zscore_anomalies, v_regimes, v_contagion,           |
|             mv_daily_summary (materialized)                       |
|  ops:       alerts, price_audit (JSONB), advice_backtest          |
|  api:       fn_sell_advice, fn_contagion_report, fn_regime        |
|  triggers:  trg_audit_price, trg_price_spike                      |
+-------------------------------------------------------------------+
                                 |
                                 v  (whitelisted api.* JSON only)
+-------------------------------------------------------------------+
|  Python Layer (loader.py, advisor.py, app.py)                     |
|  -> Gemini Flash (free tier) narrates JSON in English / Telugu    |
|  -> Streamlit Community Cloud UI (Alerts | Sell Advice | Backtest)|
+-------------------------------------------------------------------+
```

## Setup Steps (Free Tier)
1. **Database:** Create a free PostgreSQL 16 database on Supabase, Neon, or local Postgres.
2. **Run SQL in order:**
   ```bash
   psql "$DATABASE_URL" -f sql/001_schema.sql
   psql "$DATABASE_URL" -f sql/002_seed.sql
   psql "$DATABASE_URL" -f sql/003_analytics_views.sql
   psql "$DATABASE_URL" -f sql/004_triggers_audit.sql
   psql "$DATABASE_URL" -f sql/005_api_functions.sql
   psql "$DATABASE_URL" -f sql/006_backtest_proc.sql
   psql "$DATABASE_URL" -f sql/007_tests.sql
   ```
3. **Python & Streamlit:**
   ```bash
   pip install -r requirements.txt
   export DATABASE_URL="postgresql://..."
   export GEMINI_API_KEY="your_free_gemini_flash_key"
   streamlit run python/app.py
   ```

## Data Disclosure
Public Agmarknet data can be bulk-loaded via `python/loader.py` (`COPY`). When Agmarknet is unavailable offline, `sql/002_seed.sql` generates 180 days of deterministic, seeded random-walk prices (`setseed(0.42)`) with seasonal sine waves and synthetic price shocks across 8 AP mandis and 6 commodities.

## Limitations & Future Work
- **Limitations:** Synthetic seed prices do not capture sudden export-ban policy shocks; transport costs are static per route.
- **Future Work:** Live Agmarknet API ingestion cron, dynamic diesel-indexed freight rates, and WhatsApp/SMS delivery of Telugu advisories.

## Changelog (v1 to v2)
- Added `analytics.sp_refresh_daily_summary()` for non-blocking concurrent materialized view refreshes.
- Added `api.fn_backtest_summary()` for aggregated 7-day backtest hit-rate metrics.
- Moved `move_arbitrage_min_inr` and `max_storage_loss_pct` into `core.config` (zero hardcoded thresholds).
- Added 5-minute TTL response caching in `python/advisor.py` and a **Contagion Map** page in `python/app.py`.
- Expanded `sql/007_tests.sql` from 32 to 42 SQL assertion tests covering edge cases.
