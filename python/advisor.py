"""Gemini Flash narrator for whitelisted MandiSentinel api.* SQL functions."""

from __future__ import annotations

import json
import os
import time
from typing import Any

import psycopg
from dotenv import load_dotenv
from google import genai

load_dotenv()

GEMINI_MODEL = "gemini-2.0-flash"
_CACHE_TTL_SECONDS = 300
_ADVISORY_CACHE: dict[str, tuple[float, str]] = {}


def _get_dsn() -> str:
    dsn = os.getenv("DATABASE_URL")
    if not dsn:
        raise RuntimeError("DATABASE_URL environment variable is not set.")
    return dsn


def fetch_sell_advice(mandi: str, commodity: str, lot_kg: float) -> dict[str, Any]:
    """Call whitelisted api.fn_sell_advice and return a JSON-serializable dict."""
    with psycopg.connect(_get_dsn()) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT
                    action_recommended, mandi_name, commodity_name,
                    lot_quintals, local_modal_price, local_pct_60d,
                    best_target_mandi, net_gain_per_qtl, total_lot_value_inr,
                    reason_code
                FROM api.fn_sell_advice(%s::TEXT, %s::TEXT, %s::NUMERIC);
                """,
                (mandi, commodity, lot_kg),
            )
            row = cur.fetchone()
            if not row:
                return {}
            cols = [desc.name for desc in cur.description]
            return {k: (float(v) if hasattr(v, "as_tuple") else v) for k, v in zip(cols, row)}


def fetch_regime(mandi: str, commodity: str) -> list[dict[str, Any]]:
    """Call whitelisted api.fn_regime and return recent regime rows."""
    with psycopg.connect(_get_dsn()) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT
                    mandi_name, commodity_name, regime_label,
                    start_date, end_date, duration_days,
                    avg_modal_price, avg_z_score
                FROM api.fn_regime(%s, %s);
                """,
                (mandi, commodity),
            )
            cols = [desc.name for desc in cur.description]
            return [
                {k: (str(v) if hasattr(v, "isoformat") else float(v) if hasattr(v, "as_tuple") else v)
                 for k, v in zip(cols, r)}
                for r in cur.fetchall()
            ]


def fetch_contagion_report(mandi: str) -> list[dict[str, Any]]:
    """Call whitelisted api.fn_contagion_report and return propagation rows."""
    with psycopg.connect(_get_dsn()) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT
                    origin_mandi, target_mandi, commodity_name,
                    spike_date, hop_count, propagation_score,
                    contagion_confirmed
                FROM api.fn_contagion_report(%s);
                """,
                (mandi,),
            )
            cols = [desc.name for desc in cur.description]
            return [
                {k: (str(v) if hasattr(v, "isoformat") else float(v) if hasattr(v, "as_tuple") else v)
                 for k, v in zip(cols, r)}
                for r in cur.fetchall()
            ]


def _fallback_advisory(advice: dict[str, Any], language: str) -> str:
    """Deterministic fallback text when Gemini Flash API is unavailable."""
    if not advice:
        return "No advisory data available for the selected mandi and commodity."
    action = advice.get("action_recommended", "SELL")
    mandi = advice.get("mandi_name", "")
    comm = advice.get("commodity_name", "")
    price = advice.get("local_modal_price", 0)
    target = advice.get("best_target_mandi", mandi)
    val = advice.get("total_lot_value_inr", 0)

    if language.lower() == "telugu":
        return (
            f"{mandi} లో {comm} ధర క్వింటాల్‌కు ₹{price} వద్ద ఉంది; సిఫార్సు: {action} ({target}).\n"
            f"మీ లాట్ అంచనా విలువ ₹{val}."
        )
    return (
        f"Recommendation for {comm} at {mandi}: {action} (target: {target}) at ₹{price}/quintal.\n"
        f"Estimated total lot value: ₹{val}."
    )


def narrate_advisory(
    advice: dict[str, Any],
    language: str = "English",
    max_retries: int = 2,
) -> str:
    """
    Send whitelisted JSON from api.fn_sell_advice to Gemini Flash to generate
    a 2-line farmer advisory in English or Telugu.
    Falls back to deterministic text if the API key is missing or calls fail.
    """
    api_key = os.getenv("GEMINI_API_KEY")
    if not api_key or not advice:
        return _fallback_advisory(advice, language)

    cache_key = f"{language}:{json.dumps(advice, sort_keys=True)}"
    now = time.time()
    if cache_key in _ADVISORY_CACHE:
        ts, cached_text = _ADVISORY_CACHE[cache_key]
        if now - ts < _CACHE_TTL_SECONDS:
            return cached_text

    prompt = (
        f"You are an agricultural market advisor for Andhra Pradesh farmers.\n"
        f"Write a clear 2-line advisory in simple {language} based ONLY on the JSON below.\n"
        f"STRICT RULE: Do NOT invent or include any numbers not present in the JSON.\n\n"
        f"JSON:\n{json.dumps(advice, indent=2)}"
    )

    client = genai.Client(api_key=api_key)
    for attempt in range(max_retries + 1):
        try:
            response = client.models.generate_content(
                model=GEMINI_MODEL,
                contents=prompt,
            )
            text = (response.text or "").strip()
            if text:
                _ADVISORY_CACHE[cache_key] = (time.time(), text)
                return text
        except Exception:
            if attempt < max_retries:
                time.sleep(1.5 * (attempt + 1))
    return _fallback_advisory(advice, language)
