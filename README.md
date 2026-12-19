# MandiSentinel 🌾

**An SQL-native early-warning and sell-advisory engine for Andhra Pradesh agricultural mandis.**

[![PostgreSQL 16](https://img.shields.io/badge/PostgreSQL-16-336791?logo=postgresql&logoColor=white)](https://www.postgresql.org/)
[![Streamlit](https://img.shields.io/badge/Streamlit-UI-FF4B4B?logo=streamlit&logoColor=white)](https://streamlit.io/)
[![Gemini Flash](https://img.shields.io/badge/Gemini-2.0%20Flash-4285F4?logo=google&logoColor=white)](https://ai.google.dev/)

---

## 1. Problem Statement
Farmers in Andhra Pradesh typically sell produce at their nearest mandi without knowing whether a neighboring mandi pays more after transport and storage loss, and they rarely receive early warnings of price shocks or sustained market regimes.

## 2. Core Design Principle
At least **85% of the analytical logic lives inside PostgreSQL 16** (window functions, recursive CTEs, gaps-and-islands, triggers, PL/pgSQL procedures, and materialized views). Python is used strictly for bulk `COPY` loading, calling whitelisted `api.*` stored functions, narrating JSON outputs via **Gemini Flash** (free tier, with deterministic English/Telugu fallback), and serving a thin **Streamlit** UI. **Gemini Flash never writes SQL.**

---

## 3. Four Core Innovations
1. **Shock Contagion Graph (`analytics.v_contagion`):** A recursive CTE (`WITH RECURSIVE`) walks `core.mandi_routes` up to 3 hops with cycle-prevention arrays (`path_ids`) and exponential hop decay to score whether a price spike propagates to neighboring mandis within 1–3 days.
2. **Hold-or-Sell Net-Realization Engine (`api.fn_sell_advice`):** Compares today's modal price to the 60-day percentile at each reachable mandi, subtracts route transport cost and daily storage loss, and returns `SELL`, `HOLD`, or `MOVE`.
3. **Self-Backtesting Advisor (`ops.sp_run_backtest` & `api.fn_backtest_summary`):** Replays historical dates, applies the Hold-or-Sell rule, and grades recommendations against actual prices 7 days later in `ops.advice_backtest`.
4. **Regime Detection (`analytics.v_regimes`):** Uses gaps-and-islands (`ROW_NUMBER()` differencing) over daily z-scores to classify sustained `BULL`, `BEAR`, and `STABLE` market regimes.

---

## 4. Architecture
```text
+-------------------------------------------------------------------+
|                        PostgreSQL 16 (Free Tier)                  |
|  core:      mandis, commodities, daily_prices, mandi_routes       |
|  analytics: v_zscore_anomalies, v_regimes, v_contagion,           |
|             mv_daily_summary (materialized + sp_refresh)          |
|  ops:       alerts, price_audit (JSONB), advice_backtest          |
|  api:       fn_sell_advice, fn_contagion_report, fn_regime,       |
|             fn_backtest_summary                                   |
|  triggers:  trg_audit_price, trg_price_spike                      |
+-------------------------------------------------------------------+
                                 |
                                 v  (whitelisted api.* JSON only)
+-------------------------------------------------------------------+
|  Python Layer (loader.py, advisor.py, app.py)                     |
|  -> Gemini Flash (free tier, 5-min cache + English/Telugu fallback|
|  -> Streamlit UI (Alerts | Sell Advice | Contagion Map | Backtest)|
+-------------------------------------------------------------------+
```

---

## 5. Quickstart (100% Free Tier)

### Step 1: Clone & Configure
```bash
git clone https://github.com/SatyaRamDinkar/mandi-sentinel.git
cd mandi-sentinel
cp .env.example .env
# Edit .env and set DATABASE_URL (Neon / Supabase / local PostgreSQL 16)
# Optional: set GEMINI_API_KEY for Gemini Flash narration (works without it!)
```

### Step 2: Run SQL Pipeline (in order)
```bash
psql "$DATABASE_URL" -f sql/001_schema.sql
psql "$DATABASE_URL" -f sql/002_seed.sql
psql "$DATABASE_URL" -f sql/003_analytics_views.sql
psql "$DATABASE_URL" -f sql/004_triggers_audit.sql
psql "$DATABASE_URL" -f sql/005_api_functions.sql
psql "$DATABASE_URL" -f sql/006_backtest_proc.sql
psql "$DATABASE_URL" -f sql/007_tests.sql
```
*(Or on Windows PowerShell: `.\scripts\run_all.ps1`)*

### Step 3: Install Python Dependencies & Launch UI
```bash
pip install -r requirements.txt
python -m pytest -q
streamlit run python/app.py
```
Then open the local Streamlit UI at: **http://localhost:8501**

---

## 6. Data Disclosure
Public Agmarknet data can be bulk-loaded via `python/loader.py` (`COPY`). When Agmarknet is unavailable offline, `sql/002_seed.sql` generates 180 days of deterministic, seeded random-walk prices (`setseed(0.42)`) with seasonal sine waves and synthetic price shocks across 8 AP mandis and 6 commodities.

## 7. Changelog (v1 to v2)
- Added `analytics.sp_refresh_daily_summary()` for non-blocking concurrent materialized view refreshes.
- Added `api.fn_backtest_summary()` for aggregated 7-day backtest hit-rate metrics.
- Moved `move_arbitrage_min_inr` and `max_storage_loss_pct` into `core.config` (zero hardcoded thresholds).
- Added 5-minute TTL response caching in `python/advisor.py` and a **Contagion Map** page in `python/app.py`.
- Expanded `sql/007_tests.sql` from 32 to 42 SQL assertion tests + added `tests/test_python.py` (`pytest`).
