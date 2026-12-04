# Lesson 00 · What you have already built with dbt and Snowflake, and how to say it (≈ 30 min)

Read this before D01. It answers "what have I actually done?", points to the code, and gives the
honest sentence for each piece. Interviewers check claims against code; the sentences below survive that.

## 1. Your timeline

| Date (2026) | What happened | Where |
|---|---|---|
| 19 Oct | **ShopFlow**: your first dbt study project, a star schema on DuckDB with deliberately messy data | `studies/Dbt_modeling/01-dbt-modeling` |
| 22 Oct | **Jobs Index moves to dbt**: the lakehouse models leave Python-rendered SQL strings and become a dbt project with a DuckDB and a Databricks target | `remote-jobs-base-main/dbt/` (private) |
| 31 Oct – 1 Nov | Gold changes in dbt: time to close by job category; old jobs first seen late labelled BACKFILL, not NEW_POSTING | same |
| 22 Nov | The **daily run builds the lakehouse with dbt on DuckDB** (on your Oracle VM); Databricks becomes optional | `.github/workflows/daily-pipeline.yml` |
| 14 Nov | **Showcase**: the real dbt models and tests published (10 models, 19 data tests, 2 unit tests), runnable on fake data | `projects/jobs-index-showcase/dbt/` → github.com/pedrororo/jobs-index-showcase |
| 1–3 Dec | **de-incident-lab** public: 24 incidents, 124 tests; 15–19 modelling, 20–24 Snowflake scenarios | github.com/pedrororo/de-incident-lab |
| 4 Dec → | **This gym**: dbt on DuckDB and Snowflake, with exercises | `studies/snowflake_dbt_gym` |

So: **dbt in your own production pipeline since 22 Oct 2026, daily.** Not at an employer (Artemis was
PySpark and SQL on Databricks, without dbt).

## 2. Jobs Index with dbt: the strongest thing you have

**What it is.** The pipeline writes each run's events as Parquet (bronze). dbt builds:
- **staging:** 4 views, one per bronze source, explicit columns and types;
- **silver:** `silver_job_events` (events with `open_reason`, `is_reliable_close`), `silver_job_attributes`
  (latest attributes, SCD Type 1), `silver_job_history_scd2` (SCD Type 2, one version per run that
  changed a job, **incremental**);
- **gold:** `gold_daily_lifecycle` (new postings and closures, apart from coverage changes),
  `gold_time_to_close` (Kaplan-Meier days open), `gold_quality_checks`.

**What makes it senior-level, and the gym lesson that drills it:**

| In Jobs Index | Why it matters | Gym lesson |
|---|---|---|
| `silver_job_history_scd2.sql`: incremental SCD2 from **events**, `MERGE` on Databricks, delete+insert on DuckDB | You chose "build from events" over `dbt snapshot` because you have the change log | D04, D05 |
| `macros/cross_db.sql`: 6 macros, 5 of them dispatched per engine (`default__` DuckDB, `spark__` Databricks) | One project, two engines; differences isolated and named | D01, S08 |
| Tests: `scd2_one_current_version_per_job`, `scd2_versions_are_contiguous`, `scd2_covers_every_run`, `time_to_close_is_consistent`; unit tests for Kaplan-Meier | Business rules as tests; a late run (backfill) is caught, not silently missed | D02, D05 |
| The migration check: every table compared both ways with `EXCEPT ALL`, **0 differing rows** across six tables (415,313 events, 356,025 SCD2 rows) | You proved a rewrite changed nothing before deleting the old code | D05 (the same `except` test) |
| `gold_daily_lifecycle` separates new postings from coverage changes | A change in what you measure isn't a change in the world | D03 (missing vs zero) |

**Say it (PT, 40 s):**
> "No meu projeto Jobs Index, a transformação é em dbt desde outubro: staging, silver e gold, rodando
> todo dia em DuckDB. A silver tem uma SCD tipo 2 incremental, construída dos eventos de cada execução,
> com MERGE no Databricks e delete+insert no DuckDB. As diferenças entre motores ficam em macros com
> dispatch. Quando migrei de SQL gerado em Python para dbt, comparei cada tabela nos dois sentidos com
> EXCEPT ALL: zero linhas diferentes em seis tabelas, 356 mil linhas de histórico. Os testes cobrem as
> regras da SCD2, por exemplo uma versão atual por vaga."

**Don't say** "I run dbt on Databricks every day". True version: the dbt project has a Databricks target
and Spark versions of its macros; the scheduled Databricks job still runs a hand-written SQL copy, kept
equal by a check script; moving it to `dbt build --target databricks` is the open next step
(`docs/DBT.md`, `docs/DATABRICKS.md`). Since 22 Nov the daily build is DuckDB; Databricks is optional.

**Read the code (15 min, before an interview):** open these five and say in one sentence what each does:
`dbt/dbt_project.yml` → `macros/cross_db.sql` → `models/silver/silver_job_history_scd2.sql` (read the
header comment) → `tests/scd2_covers_every_run.sql` → `models/gold/_gold_unit_tests.yml`.

## 3. The showcase: what a recruiter can open

github.com/pedrororo/jobs-index-showcase is a write-up of the pipeline plus `dbt/`: **the real models,
macros and tests**, running on fake bronze data (`export_bronze.py` makes it) with `dbt build`. This is
the link to send when someone asks "can I see your dbt?". The pipeline itself stays private (its company
and board lists are the asset). Check it builds before an interview: `cd projects/jobs-index-showcase/dbt`
and follow its README (`dbt build --profiles-dir .`; run it twice to take the incremental path).

## 4. de-incident-lab incidents 20–24: what they prove, and what they don't

| # | Incident | The fix you can explain | Gym lesson that runs it for real |
|---|---|---|---|
| 20 | `MERGE` from a stream produces duplicates | dedup per key (`QUALIFY ROW_NUMBER()`) before the `MERGE` | S04 |
| 21 | VARIANT schema drift breaks a flattened view | `TRY_` casts, `IS_OBJECT` branches, a drift check | S03 |
| 22 | Warehouse cost spike: runaway query, no auto-suspend | `AUTO_SUSPEND`, statement timeout, resource monitor, pruning | S01, S06 |
| 23 | Late data: an event-time watermark misses rows | watermark on load time + lookback + unique key | D05 |
| 24 | Accidental DELETE, recovered with Time Travel (+ grants, masking) | `BEFORE (STATEMENT => ...)`, clone + swap, least privilege, masking | S05, S07 |

**What they prove:** you know how these systems fail and how to detect, fix and prevent it (each has a
postmortem and tests). **What they don't:** they run on **local stand-ins** (SQLite/DuckDB), and the
Snowflake SQL in `warehouse/snowflake/` was written from the docs and **never run on an account**
(the lab's `docs/snowflake_trial.md` says so). Say "cenários de Snowflake", never "pipelines em Snowflake".

**How the gym closes that gap:** after S01–S08 you have a trial account with the same objects. Running
the lab's `warehouse/snowflake/00_setup.sql`, `20_*.sql` ... `24_*.sql` there, fixing what breaks, and
updating the lab's "Not executed here" section is capstone A (README). Then the true sentence becomes
"I ran these scenarios on a Snowflake trial; here are the query IDs."

## 5. ShopFlow (`studies/Dbt_modeling/01-dbt-modeling`)

A star schema on DuckDB with messy raw data: CDC-style dedup (`stg_customers`), point-in-time prices
(the price valid on the order date), an incremental fact with a late-data lookback, an SCD2 snapshot,
generic, custom and reconciliation tests, and `DECISIONS.md` / `CHALLENGES.md`. It's a study project:
mention it only if asked how you learned dbt modelling. The gym covers the same ideas with checks you
can rerun.

## 6. The gym itself: how to own it

The gym was generated with Claude's help in one night. It becomes **your** experience the way the lab
did: when you've run every check, broken and fixed each trap, rewritten the core files blind, and can
answer the "say it" questions without notes. Until then it's study material. When asked how you work
with AI tools, this is a true example: "I use AI to build practice environments fast, then I
do the reps myself until I can rebuild them without help."

## 7. The three sentences to memorise

1. **dbt:** "dbt in my own daily pipeline since October: staging, silver, gold, an incremental SCD2 from
   events, two engines through dispatch macros, and tests for the business rules."
2. **Snowflake, before the trial:** "No production Snowflake. I know its failure modes through five
   scenarios in my public lab, and Databricks/Delta covers the same ideas in production."
3. **Snowflake, after S01–S08:** "...and I ran the same dbt project on a Snowflake trial: COPY INTO loads,
   CDC with streams and MERGE, Time Travel, masking policies, with the numbers matching DuckDB."

Log it: one row in `LOG.md` ("Lesson 00 read; 5 Jobs Index files opened").
