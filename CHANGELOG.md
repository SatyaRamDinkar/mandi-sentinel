# Changelog — MandiSentinel

## v2.0.0
- **Added `analytics.sp_refresh_daily_summary()`** (`003_analytics_views.sql`): Enables non-blocking concurrent refreshes of `mv_daily_summary`.
- **Added `api.fn_backtest_summary()`** (`005_api_functions.sql`): Exposes aggregated 7-day backtest hit rates and returns via the whitelisted `api` schema.
- **Removed hardcoded thresholds** (`002_seed.sql`, `005_api_functions.sql`): Moved `move_arbitrage_min_inr` and `max_storage_loss_pct` into `core.config`.
- **Added Gemini Flash response caching** (`python/advisor.py`): 5-minute in-memory TTL cache reduces free-tier API calls.
- **Added Contagion Map UI page** (`python/app.py`): Dedicated 4th page for exploring recursive-CTE shock propagation paths.
- **Expanded test suite to 42 assertions** (`007_tests.sql`): Added edge-case tests for NULL prices, zero arrivals, isolated mandis, division-by-zero z-scores, and empty backtest windows.

## v1.0.0
- Initial release with 4-schema PostgreSQL 16 architecture, 4 core innovations, Gemini Flash narrator, and 3-page Streamlit UI.
