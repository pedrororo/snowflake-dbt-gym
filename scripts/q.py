#!/usr/bin/env python3
"""Run SQL against gym.duckdb and print the result.

Usage: q.py "select ..." ["select ..."]        read-only
       q.py --write "drop schema ..."          for statements that change the database
"""
import sys
from pathlib import Path

import duckdb

args = sys.argv[1:]
write = bool(args) and args[0] == "--write"
if write:
    args = args[1:]
con = duckdb.connect(str(Path(__file__).resolve().parents[1] / "gym.duckdb"), read_only=not write)
for statement in args:
    result = con.sql(statement)
    if result is not None:
        result.show(max_width=220)
con.close()
