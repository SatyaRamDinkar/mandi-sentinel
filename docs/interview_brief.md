# Interview Brief — MandiSentinel

## 60-Second Explanation
> “MandiSentinel is an SQL-native early-warning and sell-advisory engine for Andhra Pradesh agricultural mandis. Instead of pulling data into Python for ML, 85%+ of the analytics run directly inside PostgreSQL 16: rolling 30-day z-scores flag price spikes, a gaps-and-islands view classifies sustained bull/bear regimes, and a recursive CTE walks `mandi_routes` with hop decay to score shock contagion. A stored procedure even backtests its own recommendations against prices 7 days later. Python only handles bulk `COPY` loading, a Streamlit UI, and passing whitelisted `api.*` JSON to Gemini Flash to generate a grounded 2-line advisory in English or Telugu.”

## 5 Likely Interview Questions & Answers
1. **Why put 85%+ of the logic in PostgreSQL instead of Python/Pandas?**
   - Eliminates network/serialization overhead, leverages B-tree indexes (`idx_daily_prices_mandi_comm_date`), and enforces data integrity at the storage layer.
2. **How do you prevent cycles in the recursive CTE (`v_contagion`)?**
   - By tracking visited `mandi_id`s in an `ARRAY` (`path_ids`) and filtering `NOT (r.target_mandi_id = ANY(rw.path_ids))` alongside `hop_count < max_hops`.
3. **How do you prevent Gemini Flash from hallucinating prices?**
   - Gemini Flash never writes SQL and only receives JSON from whitelisted `api.*` functions, with a strict prompt forbidding any numbers not present in the JSON, plus a deterministic fallback.
4. **How does Gaps-and-Islands regime detection work?**
   - We subtract `ROW_NUMBER()` partitioned by `(mandi_id, commodity_id, daily_regime)` from `ROW_NUMBER()` partitioned by `(mandi_id, commodity_id)` to group consecutive identical days into islands.
5. **What happens if `daily_prices` grows beyond 1 million rows?**
   - `core.daily_prices` is designed for `PARTITION BY RANGE (price_date)` by year so queries prune irrelevant partitions.

## Resume Bullet
> **MandiSentinel — SQL-Native Agricultural Market Engine** | *PostgreSQL 16, PL/pgSQL, Gemini Flash, Streamlit*
> Built an SQL-native early-warning and sell-advisory engine (85%+ logic in PostgreSQL) with recursive-CTE shock contagion, gaps-and-islands regime detection, and 7-day self-backtesting (91.39% `SELL` hit rate / 65.81% `HOLD` hit rate on live Supabase replay), paired with a cached Gemini Flash English/Telugu narrator.
