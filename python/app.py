"""MandiSentinel Streamlit UI: Fast, cached, professional dashboard."""

from __future__ import annotations

import os

import pandas as pd
import psycopg
import streamlit as st
from dotenv import load_dotenv

from advisor import (
    fetch_contagion_report,
    fetch_regime,
    fetch_sell_advice,
    narrate_advisory,
)

load_dotenv()

st.set_page_config(
    page_title="MandiSentinel | AP Mandi Intelligence",
    page_icon="🌾",
    layout="wide",
    initial_sidebar_state="expanded",
)

# Subtle styling for KPI cards and cleaner spacing
st.markdown(
    """
    <style>
    .block-container { padding-top: 1.5rem; padding-bottom: 2rem; }
    div[data-testid="stMetric"] {
        background-color: rgba(255, 255, 255, 0.04);
        border: 1px solid rgba(255, 255, 255, 0.10);
        border-radius: 10px;
        padding: 12px 16px;
    }
    </style>
    """,
    unsafe_allow_html=True,
)

MANDIS = [
    "Guntur", "Vijayawada", "Kurnool", "Rajahmundry",
    "Tirupati", "Anantapur", "Nellore", "Visakhapatnam",
]
COMMODITIES = [
    "Chilli (Teja)", "Turmeric", "Tomato",
    "Onion", "Paddy (Sona)", "Cotton",
]


@st.cache_data(ttl=120, show_spinner=False)
def _query_df(sql: str) -> pd.DataFrame:
    """Execute a read-only SQL query with 2-minute caching to eliminate lag."""
    dsn = os.getenv("DATABASE_URL")
    if not dsn:
        return pd.DataFrame()
    with psycopg.connect(dsn) as conn:
        return pd.read_sql_query(sql, conn)


@st.cache_data(ttl=120, show_spinner=False)
def _cached_sell_advice(mandi: str, commodity: str, lot_kg: float) -> dict:
    return fetch_sell_advice(mandi, commodity, lot_kg)


@st.cache_data(ttl=120, show_spinner=False)
def _cached_regime(mandi: str, commodity: str) -> list[dict]:
    return fetch_regime(mandi, commodity)


@st.cache_data(ttl=120, show_spinner=False)
def _cached_contagion(mandi: str) -> list[dict]:
    return fetch_contagion_report(mandi)


# Header
st.title("🌾 MandiSentinel")
st.caption("SQL-Native Early-Warning & Sell-Advisory Engine for Andhra Pradesh Mandis")

if not os.getenv("DATABASE_URL"):
    st.error("DATABASE_URL is not set in `.env`.")
    st.stop()

# Sidebar
with st.sidebar:
    st.header("Navigation")
    page = st.radio(
        "Select View",
        ["Alerts", "Sell Advice", "Contagion Map", "Backtest Results"],
        label_visibility="collapsed",
    )
    st.divider()
    if st.button("🔄 Refresh Cache", use_container_width=True):
        st.cache_data.clear()
        st.rerun()
    st.caption("85%+ analytics executed in PostgreSQL 16")

# ----------------------------------------------------------------------------
# Page 1: Alerts
# ----------------------------------------------------------------------------
if page == "Alerts":
    st.subheader("🚨 Real-Time Price Spike & Crash Alerts")
    alerts_df = _query_df(
        """
        SELECT
            a.alert_date, m.mandi_name, c.commodity_name,
            a.alert_type, a.z_score, a.modal_price, a.message
        FROM ops.alerts a
        JOIN core.mandis m ON m.mandi_id = a.mandi_id
        JOIN core.commodities c ON c.commodity_id = a.commodity_id
        ORDER BY a.alert_date DESC, a.alert_id DESC
        LIMIT 100;
        """
    )
    if alerts_df.empty:
        st.info("No alerts recorded yet.")
    else:
        c1, c2, c3 = st.columns(3)
        c1.metric("Total Alerts", len(alerts_df))
        c2.metric("Price Spikes", int((alerts_df["alert_type"] == "PRICE_SPIKE").sum()))
        c3.metric("Price Crashes", int((alerts_df["alert_type"] == "PRICE_CRASH").sum()))
        st.dataframe(alerts_df, use_container_width=True, hide_index=True)

# ----------------------------------------------------------------------------
# Page 2: Sell Advice
# ----------------------------------------------------------------------------
elif page == "Sell Advice":
    st.subheader("💡 Hold-or-Sell Farmer Advisory")
    col1, col2, col3, col4 = st.columns(4)
    mandi = col1.selectbox("Mandi", MANDIS)
    commodity = col2.selectbox("Commodity", COMMODITIES)
    lot_kg = col3.number_input(
        "Lot Weight (kg)", min_value=100.0, max_value=50000.0, value=1000.0, step=100.0
    )
    language = col4.selectbox("Language", ["English", "Telugu"])

    if st.button("Get Advisory", type="primary", use_container_width=True):
        with st.spinner("Computing SQL-native advisory..."):
            advice = _cached_sell_advice(mandi, commodity, float(lot_kg))
            regimes = _cached_regime(mandi, commodity)
            contagion = _cached_contagion(mandi)

        if not advice:
            st.warning("No pricing data found for this mandi/commodity.")
        else:
            action = advice.get("action_recommended", "SELL")
            m1, m2, m3, m4 = st.columns(4)
            m1.metric("Recommended Action", action)
            m2.metric("Local Modal Price", f"₹{advice.get('local_modal_price', 0):,.2f}/qtl")
            m3.metric("60-Day Percentile", f"{advice.get('local_pct_60d', 0) * 100:.1f}%")
            m4.metric("Est. Lot Value", f"₹{advice.get('total_lot_value_inr', 0):,.2f}")

            st.info(narrate_advisory(advice, language=language))

            tab1, tab2, tab3 = st.tabs(["📈 Price Regimes", "🕸️ Shock Contagion", "📄 Raw JSON"])
            with tab1:
                reg_df = pd.DataFrame(regimes)
                if reg_df.empty:
                    st.info("No sustained regimes detected.")
                else:
                    st.dataframe(reg_df, use_container_width=True, hide_index=True)
            with tab2:
                cont_df = pd.DataFrame(contagion)
                if cont_df.empty:
                    st.info("No recent shock contagion paths from this mandi.")
                else:
                    st.dataframe(cont_df, use_container_width=True, hide_index=True)
            with tab3:
                st.json(advice)

# ----------------------------------------------------------------------------
# Page 3: Contagion Map
# ----------------------------------------------------------------------------
elif page == "Contagion Map":
    st.subheader("🕸️ Shock Contagion Graph (Recursive CTE)")
    origin_mandi = st.selectbox("Origin Mandi", MANDIS)
    contagion_df = pd.DataFrame(_cached_contagion(origin_mandi))
    if contagion_df.empty:
        st.info("No recent shock contagion paths detected from this mandi.")
    else:
        c1, c2 = st.columns(2)
        c1.metric("Propagation Paths", len(contagion_df))
        c2.metric("Confirmed Contagion", int(contagion_df["contagion_confirmed"].sum()))
        st.dataframe(contagion_df, use_container_width=True, hide_index=True)

# ----------------------------------------------------------------------------
# Page 4: Backtest Results
# ----------------------------------------------------------------------------
elif page == "Backtest Results":
    st.subheader("📊 Self-Backtesting Advisor Accuracy (7-Day Replay)")
    bt_df = _query_df(
        """
        SELECT
            action_recommended, total_signals, correct_signals,
            hit_rate_pct, avg_7d_return_pct
        FROM api.fn_backtest_summary();
        """
    )
    if bt_df.empty:
        st.info("No backtest results available yet.")
    else:
        cols = st.columns(len(bt_df))
        for idx, row in bt_df.iterrows():
            cols[idx].metric(
                f"{row['action_recommended']} Hit Rate",
                f"{row['hit_rate_pct']}%",
                f"{row['avg_7d_return_pct']}% avg 7d return",
            )
        st.bar_chart(bt_df.set_index("action_recommended")["hit_rate_pct"])
        st.dataframe(bt_df, use_container_width=True, hide_index=True)
