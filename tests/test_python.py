"""Unit tests for MandiSentinel Python layer (no live DB required)."""

from __future__ import annotations

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "python"))

import advisor  # noqa: E402
import loader  # noqa: E402


def test_fallback_advisory_english(monkeypatch) -> None:
    """When GEMINI_API_KEY is unset, narrate_advisory returns deterministic English text."""
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    sample = {
        "action_recommended": "MOVE",
        "mandi_name": "Guntur",
        "commodity_name": "Chilli (Teja)",
        "local_modal_price": 16500.0,
        "best_target_mandi": "Vijayawada",
        "total_lot_value_inr": 172000.0,
    }
    text = advisor.narrate_advisory(sample, language="English")
    assert "MOVE" in text
    assert "Guntur" in text
    assert "Vijayawada" in text
    assert "16500.0" in text


def test_fallback_advisory_telugu(monkeypatch) -> None:
    """When GEMINI_API_KEY is unset, narrate_advisory returns deterministic Telugu text."""
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    sample = {
        "action_recommended": "SELL",
        "mandi_name": "Kurnool",
        "commodity_name": "Tomato",
        "local_modal_price": 2400.0,
        "best_target_mandi": "Kurnool",
        "total_lot_value_inr": 24000.0,
    }
    text = advisor.narrate_advisory(sample, language="Telugu")
    assert "Kurnool" in text
    assert "SELL" in text
    assert "2400.0" in text


def test_fallback_advisory_empty() -> None:
    """Empty advice dict returns a safe message without crashing."""
    text = advisor.narrate_advisory({}, language="English")
    assert "No advisory data available" in text


def test_export_sample_csv(tmp_path: Path) -> None:
    """loader.export_sample_csv writes valid CSV headers and rows."""
    out = tmp_path / "sample.csv"
    rows = [
        {
            "mandi_id": 1,
            "commodity_id": 1,
            "price_date": "2026-01-01",
            "min_price": 1500.0,
            "max_price": 1800.0,
            "modal_price": 1650.0,
            "arrivals_tonnes": 45.0,
        }
    ]
    result_path = loader.export_sample_csv(rows, out)
    content = result_path.read_text(encoding="utf-8")
    assert "mandi_id,commodity_id,price_date" in content
    assert "1650.0" in content
