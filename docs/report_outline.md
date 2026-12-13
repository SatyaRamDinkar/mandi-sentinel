# Capstone Report Outline — MandiSentinel

## Chapter 1: Introduction
- Background on Andhra Pradesh agricultural marketing (mandis) and price volatility.
- Problem statement: information asymmetry, lack of spatial arbitrage visibility, and absence of early-warning systems.
- Objectives & scope: 85%+ SQL-native analytical engine on free-tier PostgreSQL 16 + Gemini Flash narration.

## Chapter 2: Literature Review
- **Base Paper:** Moso, J. C., Cormier, S., de Runz, C., Fouchal, H., & Wandeto, J. M. (2021). *Anomaly Detection on Data Streams for Smart Agriculture*. Agriculture, 11(11), 1083.
  - Strengths: Unsupervised ELSCP ensemble (HBOS, MCD, IForest) with Ball Tree kNN locality.
  - Gaps addressed by MandiSentinel: Eliminates Python/PyOD data-movement overhead, adds spatial-temporal shock contagion, economic net-realization scoring, gaps-and-islands regime detection, and continuous 7-day self-backtesting.

## Chapter 3: Methodology
- Database-centric architecture (`core`, `analytics`, `ops`, `api`).
- Mathematical formulations: 30-day rolling z-score, exponential hop-decay contagion, 60-day percentile Hold-or-Sell net realization, gaps-and-islands regime segmentation.

## Chapter 4: Implementation
- Schema design, constraints, composite indexes, and `core.config` parameterization.
- Triggers (`trg_audit_price`, `trg_price_spike`) and `api.*` stored functions.
- Python `COPY` loader, Gemini Flash narrator with strict JSON grounding, and Streamlit UI.

## Chapter 5: Results & Performance
- 32/32 SQL unit tests passing (`sql/007_tests.sql`).
- Self-backtesting hit-rate metrics from `ops.advice_backtest`.
- `EXPLAIN ANALYZE` query plans confirming index usage.

## Chapter 6: Conclusion & Future Work
- Summary of contributions and roadmap for live Agmarknet integration.
