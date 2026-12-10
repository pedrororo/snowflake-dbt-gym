# Snowflake + dbt gym

[![lesson checks](https://github.com/pedrororo/snowflake-dbt-gym/actions/workflows/checks.yml/badge.svg?branch=main)](https://github.com/pedrororo/snowflake-dbt-gym/actions/workflows/checks.yml)

A dbt project for practising the parts of analytics engineering that real data makes hard. The data
is fake marketing and sales data with the traps real data has: re-sent files, restatements, time
zones, weekend FX rates, an outage, late orders, refunds, deletes, a campaign that changes channel,
JSON that drifts. The models run on **DuckDB** (free and offline; a full build takes about 20 s, and
CI runs every lesson check on each push). Each Snowflake lesson has a **worksheet** for a trial
account.

What it covers: sources and staging with deduplication and time zones · generic, singular and unit
tests with warn thresholds · grain, fan-out and an as-of FX join · SCD2 snapshots and point-in-time
joins · incremental models with late data and a lookback window · selectors, graph operators and
Slim CI (`state:modified+ --defer`) · on Snowflake: `COPY INTO`, `VARIANT`, streams and tasks, Time
Travel, cost control and masking policies.

## Quick start

```bash
git clone https://github.com/pedrororo/snowflake-dbt-gym && cd snowflake-dbt-gym
make setup     # .venv with dbt-core, dbt-duckdb and dbt-snowflake (requirements.txt)
make day1      # load batch 1 and build everything: Done. PASS=47 WARN=2
make checks    # every lesson check (D01–D06), each from a fresh day 1, as CI runs them
make help      # every target, one line each
```

The two warnings are on purpose (lesson D02). 19 orders fall on days when their ad platform reported
no spend: that's the TikTok outage of 10–12 Sep in the data. One order has a `utm_source` outside the
accepted list. Both tests warn instead of failing; more than 10 unknown sources would stop the run.

## Lessons

| Track | Lessons | Time | Needs | Done when |
|---|---|---|---|---|
| dbt, locally | [D01](lessons/D01_sources_staging.md) sources and staging · [D02](lessons/D02_tests.md) tests · [D03](lessons/D03_grain_fanout_mmm.md) grain, fan-out, MMM · [D04](lessons/D04_snapshots_scd2.md) snapshots, SCD2 · [D05](lessons/D05_incremental.md) incremental · [D06](lessons/D06_selectors_slim_ci.md) selectors, Slim CI | 6 × 45 min | this repository | each check passes, each blind rewrite takes under 5 min |
| Snowflake | [S01](lessons/S01_setup.md) setup · [S02](lessons/S02_load.md) COPY INTO · [S03](lessons/S03_variant.md) VARIANT · [S04](lessons/S04_cdc_streams_tasks.md) CDC, streams, tasks · [S05](lessons/S05_time_travel.md) Time Travel · [S06](lessons/S06_performance_cost.md) cost · [S07](lessons/S07_governance.md) masking · [S08](lessons/S08_dbt_on_snowflake.md) dbt on Snowflake | 8 × 45 min | a Snowflake trial account | S08's numbers match DuckDB |
| Capstone | one of A, B, C below | 1–3 days | the Snowflake track | a public commit |

### Capstones (after S08)

- **A. Run the incident lab's Snowflake scripts on a real account (≈ 3 h).** On the same trial, run
  [de-incident-lab](https://github.com/pedrororo/de-incident-lab)'s `warehouse/snowflake/00_setup.sql`
  and `20_*.sql` ... `24_*.sql`, fix what breaks, and record the query IDs, errors and fixes in its
  `docs/snowflake_trial.md`.
- **B. Jobs Index on Snowflake (1–2 days).** Add a `snowflake` target to the dbt project in
  [jobs-index-showcase](https://github.com/pedrororo/jobs-index-showcase), write `snowflake__` versions
  of the macros in `macros/cross_db.sql`, load the fake bronze Parquet with `COPY INTO`
  (`MATCH_BY_COLUMN_NAME`), run `dbt build --target snowflake` twice, and compare every table with
  DuckDB using `EXCEPT` both ways.
- **C. Slim CI on pull requests (≈ 3 h).** Extend the CI workflow to run
  `dbt build --select state:modified+ --defer --state ...` against DuckDB on every pull request (D06, E3).

## How a lesson works

1. **Understand** (10 min): the idea, with this data's real numbers.
2. **Practise** (10 min): `make check-D0x`; the lesson lists what you should see.
3. **Solve** (20 min): exercises; the answers are folded under "Answer" (click to open). Write yours first.
4. **Break it:** `make break-D01`, `make break-D05`: watch the test catch the bug.
5. **Rewrite blind** (5 min): close the file, write the core part from memory, diff, rerun.
6. **Say it in 60 s**: explain the idea out loud, without notes.
7. **Log** what broke and how you fixed it, one row per session, in your own `LOG.md` (git ignores it).

## How the project is organised

```mermaid
flowchart LR
    subgraph raw["raw (loaded by scripts/)"]
        r1[ad_spend]
        r2[campaigns]
        r3[fx_rates]
        r4[orders]
    end
    r1 --> s1[stg_ad_spend]
    r2 --> s2[stg_campaigns]
    r3 --> s3[stg_fx_rates]
    r4 --> s4[stg_orders]
    s2 --> snap["snap_campaigns<br/>(SCD2 snapshot)"] --> dim[dim_campaign]
    cal[int_calendar] --> fx[int_fx_daily]
    s3 --> fx --> brl[int_ad_spend_brl]
    s1 --> brl --> spend[fct_ad_spend_daily]
    dim --> spend
    s4 --> orders["fct_orders<br/>(incremental)"]
    spend & orders & dim & cal --> mmm[mart_mmm_weekly]
```

| Folder | What is there |
|---|---|
| `models/staging/` | One model per raw table (rename, cast, deduplicate), plus the sources and their tests |
| `models/intermediate/` | A calendar, daily FX rates, and ad spend converted to BRL |
| `models/marts/` | `dim_campaign`, `fct_ad_spend_daily`, `fct_orders` (incremental), `mart_mmm_weekly` |
| `models/lessons/` | `d03_fanout_wrong`: a join that inflates totals on purpose (lesson D03) |
| `snapshots/` | `snap_campaigns`: SCD2 history of each campaign (lesson D04) |
| `tests/` | Singular tests: reconciliations between layers, the dimension's date ranges, one warning |
| `macros/` | `to_brt_date`: a UTC timestamp to the São Paulo business day, per engine |
| `snowflake/` | Worksheets S01–S08: load, VARIANT, streams and tasks, time travel, cost, governance, dbt |
| `lessons/` | The lessons; `lessons/expected/` holds the expected model list for D06 |
| `scripts/` | Data generator, DuckDB loader, Snowflake upload, the `q.py` query helper |

## The data and its traps

`make data` regenerates `data/` (deterministic: the same files every time). Two batches, two mornings:
batch 1 extracted 28 Nov 09:00 UTC (history since 1 Aug), batch 2 on 30 Nov.

| Trap | Lesson |
|---|---|
| Google Ads re-sent 12 Oct: 4 rows twice | D01 |
| Orders in UTC; the business day is São Paulo's (22% of orders change date) | D01 |
| No FX rate on weekends and holidays (7 Sep, 12 Oct, 2 Nov, 20 Nov) | D03 |
| TikTok sent nothing for 10–12 Sep, but its orders exist | D02, D03 |
| Meta restated 26 Nov in batch 2 | D01, S03 |
| T02 moved to paid_video (29 Nov 13:10); M05's budget went 160 → 220 (28 Nov 18:40) | D04 |
| Late orders, refunds of old orders, a refund reversed the same day | D05, S04 |
| Two QA test orders deleted at the source | D05, S04 |
| Meta JSON: new key, new action type, string → number | S03 |
| Customers with email and phone | S07 |

## Map to common interview questions

| Question | Lessons |
|---|---|
| organise a dbt project | D01, D06 |
| generic / singular / unit tests | D02 |
| selectors | D06 |
| incremental | D05 |
| grain; star or OBT | D03 |
| SCD2 | D04 |
| Snowflake | S01–S08 |
| the stakeholder disagrees with a number | D02 E4, D03 E3 |
| Marketing Mix Modeling | D03 |
| S3 → Snowflake | S02 |
| CDC with DMS | S04 |
| PHI / masking | S07 |

## Make targets

| Target | What it does |
|---|---|
| `make day1` / `make day2` | morning 1 (reset, load batch 1, build) / morning 2 (load batch 2, build) |
| `make check-D01` ... `check-D06` | one lesson's check, from a fresh day 1 |
| `make checks` | all six (≈ 1–2 min) |
| `make break-D01`, `make break-D05` | the trap, on purpose, then the repair |
| `make docs` | dbt docs with the lineage graph on http://localhost:8080 |
| `make sqlcheck` | offline syntax check of `snowflake/*.sql` |
| `make sf-debug`, `make sf-put BATCH=N`, `make sf-build` | Snowflake: test the connection, upload a batch, build (S01, S02, S08) |

Ad-hoc SQL on the local database: `python scripts/q.py "select ..."`. dbt itself: `dbt build -s <model>`,
`dbt show -s <model>`, `dbt ls -s <selection>`.

## What's verified

- **DuckDB part:** every check, both break targets and every exercise answer in D01–D06 were run on
  4 Dec 2026; the numbers in the lessons come from those runs. CI runs every check on each push.
- **Snowflake part:** the worksheets in `snowflake/` are written from the Snowflake documentation and
  pass `make sqlcheck` (sqlglot, offline, in CI). They have **not** run on a Snowflake account yet;
  when a statement fails on a real account, the fix goes in the worksheet. Expected numbers in S02–S08
  come from the same data on DuckDB.
- **Versions:** dbt-core 1.12, dbt-duckdb 1.11, dbt-snowflake 1.12, DuckDB 1.5 (`requirements.txt`).
