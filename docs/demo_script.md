# 3-Minute Demo Script — MandiSentinel

1. **0:00–0:45 | Problem & Architecture:** Show the ASCII architecture in `README.md`—highlight that 85%+ of analytics live in PostgreSQL 16 (`core`, `analytics`, `ops`, `api`).
2. **0:45–1:30 | Alerts & Contagion Map:** Open Streamlit → **Alerts** page to show `trg_price_spike` alerts, then **Contagion Map** for `Guntur` to show recursive-CTE hop-decay propagation.
3. **1:30–2:15 | Sell Advice + Gemini Flash:** Open **Sell Advice**, select `Guntur`, `Chilli (Teja)`, `1000 kg`, `Telugu`, and click **Get Advisory** to show `MOVE`/`SELL`/`HOLD` + grounded 2-line Telugu narration.
4. **2:15–3:00 | Self-Backtesting:** Open **Backtest Results** to show `api.fn_backtest_summary()` grading historical signals against actual prices 7 days later.
