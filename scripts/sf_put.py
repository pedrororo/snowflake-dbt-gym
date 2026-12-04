#!/usr/bin/env python3
"""Upload one data batch to the Snowflake stage GYM.RAW.LANDING (lesson S02).

Reads the same environment variables as the dbt `snowflake` target:
  SNOWFLAKE_ACCOUNT            orgname-accountname (Snowsight: account menu > Connect a tool)
  SNOWFLAKE_USER               your login name
  SNOWFLAKE_PRIVATE_KEY_PATH   default ~/.snowflake/gym_rsa_key.p8 (lessons/S01, key-pair step)

Usage: sf_put.py <batch number>
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

import snowflake.connector

ROOT = Path(__file__).resolve().parents[1]


def main() -> None:
    batch = int(sys.argv[1])
    key = os.environ.get("SNOWFLAKE_PRIVATE_KEY_PATH", str(Path.home() / ".snowflake" / "gym_rsa_key.p8"))
    con = snowflake.connector.connect(
        account=os.environ["SNOWFLAKE_ACCOUNT"],
        user=os.environ["SNOWFLAKE_USER"],
        private_key_file=key,
        role="GYM_DEVELOPER",
        warehouse="GYM_WH",
        database="GYM",
        schema="RAW",
        session_parameters={"QUERY_TAG": "snowflake_dbt_gym"},
    )
    try:
        cur = con.cursor()
        for path in sorted((ROOT / "data" / f"batch_{batch}").iterdir()):
            if path.suffix not in (".csv", ".ndjson"):
                continue
            cur.execute(f"PUT 'file://{path}' @landing/batch_{batch}/ AUTO_COMPRESS = TRUE OVERWRITE = TRUE")
            row = cur.fetchone()
            print(f"  {row[6]:9} {row[0]}")
    finally:
        con.close()


if __name__ == "__main__":
    main()
