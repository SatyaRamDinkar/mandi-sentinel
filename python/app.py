"""MandiSentinel Streamlit UI: Alerts, Sell Advice, Contagion Map, and Backtest Results."""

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

# Subtle professional styling for KPI cards and action badges
st.markdown(
    """
    <style>
    .block-container { padding-top: 1.5rem; padding-bottom: 2rem; }
    div[data-testid="stMetric"] {
        background-color: rgba(255, 255, 255, 0.04);
        border: 1px solid rgba(128, 128, 128, 0.2);
        border-radius: 10px;
        padding: 12px 16px;
    }
    .advisory-card {
        padding: 16px 20px;
        border-radius: 10px;
        border-left: 5px solid #2e7d32;
        background-color: rgba(46, 125, 50, 0.08);
        margin: 12px 0;
        font-size: 1.05rem;
        line-height: 1.55;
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


@st.cache_data(ttl=60)
def _query_df(sql: str) -> pd.DataFrame:
    dsn = os.getenv("DATABASE_URL")
    if not dsn:
        return pd.DataFrame()
    with psycopg.connect(dsn) as conn:
        return pd.read_sql_query(sql, conn)


# Sidebar branding & navigation
with st.sidebar:
    st.title("🌾 MandiSentinel")
    st.caption("SQL-Native AP Mandi Early-Warning & Sell-Advisory Engine")
    st.divider()
    page = st.radio(
        "Workspace",
        ["🚨 Alerts", "💡 Sell Advice", "🕸️ Contagion Map", "📊 Backtest Results"],
        label_visibility="collapsed",
    )
    st.divider()
    st.caption("Powered by PostgreSQL 16 + Gemini Flash")

st.title("🌾 MandiSentinel")
st.caption("Real-time anomaly detection, shock contagion & hold-or-sell intelligence for Andhra Pradesh mandis")

if not os.getenv("DATABASE_URL"):
    st.error("`DATABASE_URL` is not set. Add it to `.env` and restart Streamlit.")
    st.stop()

if page == "🚨 Alerts":
    st.subheader("Price Spike & Contagion Alerts")
    alerts_df = _query_df(
        """
        SELECT
            a.alert_date,
            m.mandi_name,
            c.commodity_name,
            a.alert_type,
            a.z_score,
            a.modal_price,
            a.message
        FROM ops.alerts a
        JOIN core.mandis m ON m.mandi_id = a.mandi_id
        JOIN core.commodities c ON c.commodity_id = a.commodity_id
        ORDER BY a.alert_date DESC, a.alert_id DESC
        LIMIT 100;
        """
    )

    c1, c2, c3 = st.columns(3)
    c1.metric("Total Recent Alerts", len(alerts_df))
    c2.metric(
        "Price Spikes",
        int((alerts_df["alert_type"] == "PRICE_SPIKE").sum()) if not alerts_df.empty else 0,
    )
    c3.metric(
        "Price Crashes",
        int((alerts_df["alert_type"] == "PRICE_CRASH").sum()) if not alerts_df.empty else 0,
    )

    if alerts_df.empty:
        st.info("No alerts recorded yet.")
    else:
        f1, f2 = st.columns(2)
        sel_mandi = f1.selectbox("Filter by Mandi", ["All"] + sorted(alerts_df["mandi_name"].unique().tolist()))
        sel_type = f2.selectbox("Filter by Alert Type", ["All"] + sorted(alerts_df["alert_type"].unique().tolist()))
        filtered = alerts_df.copy()
        if sel_mandi != "All":
            filtered = filtered[filtered["mandi_name"] == sel_mandi]
        if sel_type != "All":
            filtered = filtered[filtered["alert_type"] == sel_type]
        st.dataframe(filtered, use_container_width=True, hide_index=True)

elif page == "💡 Sell Advice":
    st.subheader("Hold-or-Sell Farmer Advisory")
    with st.container(border=True):
        col1, col2, col3, col4 = st.columns(4)
        mandi = col1.selectbox("Mandi", MANDIS)
        commodity = col2.selectbox("Commodity", COMMODITIES)
        lot_kg = col3.number_input(
            "Lot Weight (kg)", min_value=100.0, max_value=50000.0, value=1000.0, step=100.0
        )
        language = col4.selectbox("Advisory Language", ["English", "Telugu"])
        run_btn = st.button("Get Advisory", type="primary", use_container_width=True)

    if run_btn:
        with st.spinner("Evaluating 60-day percentiles & reachable mandi routes..."):
            advice = fetch_sell_advice(mandi, commodity, float(lot_kg))
            advisory_text = narrate_advisory(advice, language=language)

        if not advice:
            st.warning("No pricing data found for this mandi/commodity pair.")
        else:
            action = advice.get("action_recommended", "N/A")
            m1, m2, m3, m4 = st.columns(4)
            m1.metric("Recommended Action", action, advice.get("reason_code", ""))
            m2.metric("Local Modal Price", f"₹{advice.get('local_modal_price', 0):,.2f}/qtl")
            m3.metric("60-Day Percentile", f"{advice.get('local_pct_60d', 0) * 100:.1f}%")
            m4.metric("Est. Lot Value", f"₹{advice.get('total_lot_value_inr', 0):,.2f}")

            st.markdown(
                f'<div class="advisory-card"><strong>🗣️ Farmer Advisory ({language}):</strong><br>{advisory_text.replace(chr(10), "<br>")}</div>',
                unsafe_allow_html=True,
            )

            tab1, tab2, tab3 = st.tabs(["📈 Price Regimes", "🕸️ Shock Contagion", "🧾 Raw SQL JSON"])
            with tab1:
                reg_df = pd.DataFrame(fetch_regime(mandi, commodity))
                if reg_df.empty:
                    st.info("No sustained regimes (>= 3 days) detected.")
                else:
                    st.dataframe(reg_df, use_container_width=True, hide_index=True)
            with tab2:
                cont_df = pd.DataFrame(fetch_contagion_report(mandi))
                if cont_df.empty:
                    st.info("No recent shock contagion paths from this mandi.")
                else:
                    st.dataframe(cont_df, use_container_width=True, hide_index=True)
            with tab3:
                st.json(advice)

elif page == "🕸️ Contagion Map":
    st.subheader("Shock Contagion Graph (Recursive CTE)")
    origin_mandi = st.selectbox("Select Origin Mandi", MANDIS)
    contagion_df = pd.DataFrame(fetch_contagion_report(origin_mandi))
    if contagion_df.empty:
        st.info("No recent shock contagion paths detected from this mandi.")
    else:
        c1, c2, c3 = st.columns(3)
        c1.metric("Propagation Paths", len(contagion_df))
        c2.metric("Confirmed Contagions", int(contagion_df["contagion_confirmed"].sum()))
        c3.metric("Max Propagation Score", f"{contagion_df['propagation_score'].max():.2f}")
        st.dataframe(contagion_df, use_container_width=True, hide_index=True)

elif page == "📊 Backtest Results":
    st.subheader("Self-Backtesting Advisor Accuracy (7-Day Horizon)")
    bt_df = _query_df(
        """
        SELECT
            action_recommended,
            total_signals,
            correct_signals,
            hit_rate_pct,
            avg_7d_return_pct
        FROM api.fn_backtest_summary();
        """
    )
    if bt_df.empty:
        st.info("No backtest results found. Run `CALL ops.sp_run_backtest(60);` first.")
    else:
        cols = st.columns(len(bt_df))
        for idx, row in bt_df.iterrows():
            cols[idx].metric(
                f"{row['action_recommended']} Hit Rate",
                f"{row['hit_rate_pct']}%",
                f"{int(row['correct_signals'])}/{int(row['total_signals'])} signals | {row['avg_7d_return_pct']}% 7d avg",
            )
        st.bar_chart(bt_df.set_index("action_recommended")[["hit_rate_pct"]])
        st.dataframe(bt_df, use_container_width=True, hide_index=True)
