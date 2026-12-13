"""Bulk CSV loader for MandiSentinel using PostgreSQL COPY."""

from __future__ import annotations

import csv
import io
import os
from pathlib import Path
from typing import Iterable

import psycopg
from dotenv import load_dotenv

load_dotenv()


def get_db_dsn() -> str:
    """Return PostgreSQL connection string from DATABASE_URL."""
    dsn = os.getenv("DATABASE_URL")
    if not dsn:
        raise RuntimeError("DATABASE_URL environment variable is not set.")
    return dsn


def bulk_copy_daily_prices(csv_path: Path, dsn: str | None = None) -> int:
    """
    Bulk-load daily mandi prices from a CSV file into core.daily_prices
    using PostgreSQL COPY into a temporary staging table, followed by
    an idempotent UPSERT.

    Expected CSV columns:
        mandi_id, commodity_id, price_date, min_price, max_price, modal_price, arrivals_tonnes
    """
    conn_str = dsn or get_db_dsn()
    if not csv_path.exists():
        raise FileNotFoundError(f"CSV file not found: {csv_path}")

    with psycopg.connect(conn_str) as conn:
        with conn.cursor() as cur:
            cur.execute(
                """
                CREATE TEMP TABLE tmp_daily_prices (
                    mandi_id        INTEGER,
                    commodity_id    INTEGER,
                    price_date      DATE,
                    min_price       NUMERIC(12, 2),
                    max_price       NUMERIC(12, 2),
                    modal_price     NUMERIC(12, 2),
                    arrivals_tonnes NUMERIC(12, 2)
                ) ON COMMIT DROP;
                """
            )

            with csv_path.open("r", encoding="utf-8") as f:
                with cur.copy(
                    "COPY tmp_daily_prices (mandi_id, commodity_id, price_date, "
                    "min_price, max_price, modal_price, arrivals_tonnes) "
                    "FROM STDIN WITH (FORMAT csv, HEADER true)"
                ) as copy:
                    while chunk := f.read(65536):
                        copy.write(chunk)

            cur.execute(
                """
                INSERT INTO core.daily_prices (
                    mandi_id, commodity_id, price_date,
                    min_price, max_price, modal_price, arrivals_tonnes
                )
                SELECT
                    mandi_id, commodity_id, price_date,
                    min_price, max_price, modal_price, arrivals_tonnes
                FROM tmp_daily_prices
                ON CONFLICT (mandi_id, commodity_id, price_date) DO UPDATE
                SET min_price       = EXCLUDED.min_price,
                    max_price       = EXCLUDED.max_price,
                    modal_price     = EXCLUDED.modal_price,
                    arrivals_tonnes = EXCLUDED.arrivals_tonnes;
                """
            )
            loaded = cur.rowcount
        conn.commit()
    return loaded


def export_sample_csv(rows: Iterable[dict[str, object]], out_path: Path) -> Path:
    """Write a list of price dicts to a CSV file for testing bulk_copy_daily_prices."""
    fieldnames = [
        "mandi_id", "commodity_id", "price_date",
        "min_price", "max_price", "modal_price", "arrivals_tonnes",
    ]
    buf = io.StringIO()
    writer = csv.DictWriter(buf, fieldnames=fieldnames)
    writer.writeheader()
    writer.writerows(rows)
    out_path.write_text(buf.getvalue(), encoding="utf-8")
    return out_path
