#!/usr/bin/env python3
"""Load one extraction batch into gym.duckdb, schema raw, the way an EL tool would.

Raw tables keep every column as text (as received), plus two columns the loader adds:
_file_name and _loaded_at. Raw is append-only; the staging models clean it.
A file loads once: the load log refuses a second load, like Snowflake's COPY INTO load metadata.

Usage: load_raw_duckdb.py <batch number> [--db path]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parents[1]
RAW_TABLES = ("campaigns", "ad_spend", "orders", "fx_rates", "customers")


def table_for(path: Path) -> str | None:
    """ad_spend.csv and ad_spend_resend_*.csv both go to raw.ad_spend. Other files are for Snowflake lessons."""
    for table in RAW_TABLES:
        if path.stem == table or path.stem.startswith(table + "_resend"):
            return table
    return None


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("batch", type=int)
    parser.add_argument("--db", default=str(ROOT / "gym.duckdb"))
    args = parser.parse_args()

    folder = ROOT / "data" / f"batch_{args.batch}"
    loaded_at = json.loads((folder / "_batch.json").read_text())["loaded_at"]
    con = duckdb.connect(args.db)
    con.execute("create schema if not exists raw")
    con.execute("create table if not exists raw._load_log (file_name varchar, rows_loaded bigint, loaded_at timestamp)")

    for path in sorted(folder.glob("*.csv")):
        table = table_for(path)
        if table is None:
            continue
        file_name = f"batch_{args.batch}/{path.name}"
        if con.execute("select count(*) from raw._load_log where file_name = ?", [file_name]).fetchone()[0]:
            print(f"  skip  {file_name}: already loaded")
            continue
        with path.open() as fh:
            header = fh.readline().strip().split(",")
            has_rows = bool(fh.readline().strip())
        columns = ", ".join(f'"{c}" varchar' for c in header)
        con.execute(f"create table if not exists raw.{table} ({columns}, _file_name varchar, _loaded_at timestamp)")
        rows = 0
        if has_rows:
            types = "{" + ", ".join(f"'{c}': 'VARCHAR'" for c in header) + "}"
            literal = str(path).replace("'", "''")
            rows = con.execute(
                f"insert into raw.{table} by name "
                f"select *, '{file_name}' as _file_name, cast('{loaded_at}' as timestamp) as _loaded_at "
                f"from read_csv('{literal}', header = true, columns = {types})"
            ).fetchone()[0]
        con.execute("insert into raw._load_log values (?, ?, cast(? as timestamp))", [file_name, rows, loaded_at])
        print(f"  load  {file_name:45} -> raw.{table:10} {rows:6} rows")
    con.close()


if __name__ == "__main__":
    main()
