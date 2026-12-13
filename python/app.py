"""MandiSentinel Streamlit UI: Alerts, Sell Advice, and Backtest."""

from __future__ import annotations

import os

import pandas as pd
import psycopg
import streamlit as st
from dotenv import load_dotenv

from advisor import fetch_contagion_report, fetch_regime, fetch_sell_advice, narrate_advisory

load_dotenv()

st.set_page_config(page_title="MandiSentinel", page_icon="🌾", layout="wide")
st.title("🌾 MandiSentinel — AP Mandi Early-Warning & Sell-Advisory Engine")


def _query_df(sql: str) -> pd.DataFrame:
    dsn = os.getenv("DATABASE_URL")
    if not dsn:
        st.error("DATABASE_URL is not set.")
        return pd.DataFrame()
    with psycopg.connect(dsn) as conn:
        return pd.read_sql_query(sql, conn)


page = st.sidebar.radio(
    "Navigation",
    ["Alerts", "Sell Advice", "Contagion Map", "Backtest Results"],
)

if page == "Alerts":
    st.header("🚨 Price Spike & Contagion Alerts")
    alerts_df = _query_df(
        """
        SELECT
            a.alert_date, m.mandi_name, c.commodity_name,
            a.alert_type, a.z_score, a.modal_price, a.message
        FROM ops.alerts a
        JOIN core.mandis m ON m.mandi_id = a.mandi_id
        JOIN core.commodities c ON c.commodity_id = a.commodity_id
        ORDER BY a.alert_date DESC, a.alert_id DESC
        LIMIT 50;
        """
    )
    st.dataframe(alerts_df, use_container_width=True)

elif page == "Sell Advice":
    st.header("💡 Hold-or-Sell Farmer Advisory")
    col1, col2, col3, col4 = st.columns(4)
    mandi = col1.selectbox(
        "Mandi",
        ["Guntur", "Vijayawada", "Kurnool", "Rajahmundry", "Tirupati", "Anantapur", "Nellore", "Visakhapatnam"],
    )
    commodity = col2.selectbox(
        "Commodity",
        ["Chilli (Teja)", "Turmeric", "Tomato", "Onion", "Paddy (Sona)", "Cotton"],
    )
    lot_kg = col3.number_input("Lot Weight (kg)", min_value=100.0, max_value=50000.0, value=1000.0, step=100.0)
    language = col4.selectbox("Advisory Language", ["English", "Telugu"])

    if st.button("Get Advisory", type="primary"):
        advice = fetch_sell_advice(mandi, commodity, float(lot_kg))
        st.subheader(f"Action: {advice.get('action_recommended', 'N/A')}")
        st.info(narrate_advisory(advice, language=language))
        st.json(advice)

        st.subheader("📈 Recent Price Regimes")
        st.dataframe(pd.DataFrame(fetch_regime(mandi, commodity)), use_container_width=True)

        st.subheader("🕸️ Shock Contagion Paths")
        st.dataframe(pd.DataFrame(fetch_contagion_report(mandi)), use_container_width=True)

elif page == "Contagion Map":
    st.header("🕸️ Shock Contagion Graph")
    origin_mandi = st.selectbox(
        "Origin Mandi",
        ["Guntur", "Vijayawada", "Kurnool", "Rajahmundry", "Tirupati", "Anantapur", "Nellore", "Visakhapatnam"],
    )
    contagion_df = pd.DataFrame(fetch_contagion_report(origin_mandi))
    if contagion_df.empty:
        st.info("No recent shock contagion paths detected from this mandi.")
    else:
        st.dataframe(contagion_df, use_container_width=True)

elif page == "Backtest Results":
    st.header("📊 Self-Backtesting Advisor Accuracy")
    bt_df = _query_df(
        """
        SELECT
            action_recommended, total_signals, correct_signals,
            hit_rate_pct, avg_7d_return_pct
        FROM api.fn_backtest_summary();
        """
    )
    st.dataframe(bt_df, use_container_width=True)
