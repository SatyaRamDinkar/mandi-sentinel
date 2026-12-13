# Novelty Statement — MandiSentinel

MandiSentinel extends agricultural data-stream anomaly detection (Moso et al., 2021) from isolated Python-based outlier scoring to an **SQL-native, zero-ML-training decision engine** with four core innovations:

1. **Shock Contagion Graph (Recursive CTE):** Models spatial-temporal price shock propagation across directed `mandi_routes` up to 3 hops with exponential decay (`contagion_decay_factor`), confirming neighbor spikes within a 1–3 day window.
2. **Hold-or-Sell Net-Realization Engine:** Evaluates `SELL`, `HOLD`, and `MOVE` by combining 60-day local price percentiles with reachable neighbor arbitrage net of route freight cost and commodity-specific daily storage loss.
3. **Self-Backtesting Advisor (`ops.advice_backtest`):** A stored procedure (`ops.sp_run_backtest`) that continuously replays historical dates and grades its own recommendations against actual prices 7 days later.
4. **Gaps-and-Islands Regime Detection (`analytics.v_regimes`):** Segments daily z-scores into sustained `BULL`, `BEAR`, and `STABLE` market regimes using window-function island grouping.
