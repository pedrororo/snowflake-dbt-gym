#!/usr/bin/env python3
"""Offline syntax check for snowflake/*.sql with sqlglot's Snowflake dialect (no account needed).

Each statement is parsed on its own. SELECT, INSERT, MERGE, COPY, CREATE TABLE/VIEW... must parse:
a failure there is most likely a typo. Account and admin statements sqlglot doesn't model (resource
monitors, roles, grants, tasks, policies, SHOW...) are counted as "not modelled": Snowsight checks
those when you run them.
"""
import logging
import re
import sys
from pathlib import Path

import sqlglot
from sqlglot import exp

logging.getLogger("sqlglot").setLevel(logging.ERROR)

NOT_MODELLED = re.compile(
    r"^(show|describe|desc|grant|revoke|use|list|put|execute|undrop|"
    r"alter\s+(user|warehouse|task|session|dynamic\s+table|table\s+\w+\s+(modify|add|drop))|"
    r"create\s+(or\s+replace\s+)?(resource\s+monitor|warehouse|role|task|stream|masking\s+policy|"
    r"row\s+access\s+policy|dynamic\s+table|stage|file\s+format))\b",
    re.IGNORECASE,
)


def statements(sql: str) -> list[str]:
    """Split on ';' after removing line comments (the worksheets keep ';' out of strings)."""
    code = "\n".join(line.split("--", 1)[0] for line in sql.splitlines())
    return [s.strip() for s in code.split(";") if s.strip()]


failed = 0
for path in sorted((Path(__file__).resolve().parents[1] / "snowflake").glob("*.sql")):
    parsed = unmodelled = 0
    errors = []
    for stmt in statements(path.read_text()):
        try:
            tree = sqlglot.parse_one(stmt, read="snowflake")
        except sqlglot.errors.ParseError as err:
            if NOT_MODELLED.match(stmt):
                unmodelled += 1
            else:
                errors.append(f"{stmt.splitlines()[0][:70]!r}: {str(err).splitlines()[0][:110]}")
            continue
        if isinstance(tree, exp.Command):
            unmodelled += 1
        else:
            parsed += 1
    if errors:
        failed += 1
        print(f"FAIL {path.name}")
        for e in errors:
            print(f"     {e}")
    else:
        print(f"ok   {path.name}: {parsed} statements parsed, {unmodelled} not modelled by sqlglot")
sys.exit(1 if failed else 0)
