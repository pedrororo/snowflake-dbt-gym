# D01 · Sources, staging, duplicates, time zones, freshness (≈ 45 min)

**Answers:** "Como você organiza um projeto dbt?" · "What comes after `COPY INTO`?" ·
the staging layer of your Jobs Index project.
**Before you start:** `source .venv/bin/activate` (once per terminal), then `make check-D01` (≈ 20 s).

## 1. Understand (10 min)

The gym's flow, the same in every lesson:

```
raw (text, as received)  →  staging (types, names, one row per key)  →  intermediate  →  marts
scripts/load_raw_duckdb.py   models/staging/                             models/intermediate/  models/marts/
(on Snowflake: COPY INTO, S02)
```

**raw** is written outside dbt and is append-only: every batch adds rows, nothing is updated. Every
column is text, plus two load columns: `_file_name` and `_loaded_at`. On Snowflake you get the same
two from `METADATA$FILENAME` and a default of `CURRENT_TIMESTAMP()` (lesson S02).

**Staging rules** (read `models/staging/stg_ad_spend.sql` while you read these):
1. One staging model per source table. No joins. It renames, casts, and removes duplicates.
2. The first line states the grain: `-- Grain: one row per report_date × campaign_id.`
3. Every dedup has a tie-break, so the same input gives the same output on every run.

**The trap in this data.** Google Ads re-sent the file for 2026-10-12, so 4 rows arrived twice.
`raw.ad_spend` has 1,197 rows but only 1,193 distinct day × campaign pairs. Without the dedup, the
spend of that day counts twice in every report.

**Time zones.** `ordered_at` is UTC; the business runs on São Paulo time (UTC-3 all year since 2019).
An order at 23:30 in São Paulo is 02:30 UTC the next day. In this data, **1,790 of 7,987 orders (22%)**
have a different date in UTC. `macros/to_brt_date.sql` converts, and dbt picks the right SQL for each
engine (`adapter.dispatch`): `duckdb__to_brt_date` locally, `default__to_brt_date` on Snowflake.

**Freshness.** `dbt source freshness` compares `max(_loaded_at)` with *now*: a warning after 26 h,
an error after 50 h (`models/staging/_sources.yml`). `fx_rates` has `freshness: null`, because no rate
is published on weekends and holidays, so a 2-day gap is normal there.

## 2. Practise (10 min)

`make check-D01` prints:

| What | You should see |
|---|---|
| raw vs distinct | `raw_rows 1197`, `distinct_day_campaigns 1193` |
| staging | `staging_rows 1193` |
| early-UTC orders | `O000004  2026-08-02 02:15:43  2026-08-01`: UTC says 2 Aug, São Paulo says 1 Aug |
| freshness | `ERROR STALE` for ad_spend, campaigns and orders |

The STALE errors are correct: the data was loaded on 28 Nov and "now" is days later. In production
the same error would mean "the loader stopped", and you'd want to know before anyone opens a report.

Then break it on purpose: `make break-D01`. It builds `stg_ad_spend` with the dedup switched off
(`--vars '{d01_dedup: false}'`). Expected: `FAIL 4 dbt_utils_unique_combination_of_columns_stg_ad_spend...`,
then the fixed model rebuilds and the test passes. A test that you've seen fail is a test you trust.

## 3. Solve (20 min)

**E1. Which rows are duplicated, and which copy wins?** Write the query yourself before opening the answer.

<details><summary>Answer</summary>

```bash
python scripts/q.py "select report_date, campaign_id, count(*) as n,
  string_agg(_file_name || '=' || spend, ' | ' order by _file_name) as files
  from raw.ad_spend group by all having count(*) > 1 order by 2"
```
G01–G04 on 2026-10-12, each in `batch_1/ad_spend.csv` and `batch_1/ad_spend_resend_google_2026-10-12.csv`,
with the same values. Both files have the same `_loaded_at`, so the tie-break on `_file_name desc`
decides: the re-sent file wins (`_` sorts after `.`). Without a tie-break, `row_number()` may pick a
different copy on each run. Here the values are equal, so nobody would notice. With a correction file
(different values), the dashboard would change between two runs on the same data.
</details>

**E2. A restatement.** Meta restated 2026-11-26 in batch 2 (it does this when it removes invalid
clicks). Predict M01's spend for 11-26 after day 2, then check:
`make day2` and
`python scripts/q.py "select _file_name, spend from raw.ad_spend where campaign_id = 'M01' and report_date = '2026-11-26'"`.

<details><summary>Answer</summary>

raw keeps both: 153.10 (batch 1) and 142.38 (batch 2). Staging keeps 142.38, the later `_loaded_at`.
In BRL, `fct_ad_spend_daily` shows 734.28. "Latest load wins" handles restatements and re-sent files
with one rule. Run `make day1` again afterwards: E3 and the next lessons start from day 1.
</details>

**E3. Build a staging model.** `raw.customers` is loaded but dbt doesn't know it. Declare it as a
source, write `models/staging/stg_customers.sql` (lowercase email, uppercase state, `created_at` as a
timestamp, one row per customer), and test `customer_id` with `unique` and `not_null`.
Check: `dbt build -s stg_customers` → 1 view, 2 tests passing; 1,800 rows; 10 states. Keep it: S07
masks its email and phone.

<details><summary>Answer</summary>

In `models/staging/_sources.yml`, under `tables:`:
```yaml
      - name: customers
        description: Customer master, full extract. Has personal data (email, phone); lesson S07 masks it.
```
In `models/staging/_staging.yml`, under `models:` (above `unit_tests:`):
```yaml
  - name: stg_customers
    columns:
      - name: customer_id
        data_tests: [unique, not_null]
```
`models/staging/stg_customers.sql`:
```sql
-- Grain: one row per customer, the latest load.
select
    customer_id,
    lower(email)                  as email,
    phone,
    upper(state)                  as state,
    cast(created_at as timestamp) as created_at,
    _loaded_at
from {{ source('raw', 'customers') }}
qualify row_number() over (partition by customer_id order by _loaded_at desc) = 1
```
</details>

**E4. Freshness in a daily job.** Answer in two sentences each, then compare:
(a) Why no freshness on `fx_rates`? (b) A source loads every hour: what thresholds? (c) Where does
`dbt source freshness` go in the daily job?

<details><summary>Answer</summary>

(a) No rate on weekends and holidays, so 50 h without a row is normal there (Friday → Monday is 72 h).
A better check would count business days; dbt's built-in check can't. (b) Warn after ~2 h, error after
~6 h: a couple of missed loads, not one. (c) First step, before `dbt build`. If a source is stale,
alert and stop (or build and label the report as stale); never publish yesterday's numbers as today's.
dbt can also build only what got fresher: `dbt build --select source_status:fresher+` (needs the
previous run's `sources.json` passed with `--state`).
</details>

## 4. Rewrite blind (5 min)

Close everything. Rewrite `stg_ad_spend.sql` from memory in a scratch file: the typed CTE, then the
`QUALIFY` with its tie-break. Compare with `diff`, then run `dbt build -s stg_ad_spend`. Repeat
tomorrow until you write it in under 3 minutes.

## 5. Say it in 60 s (PT)

> "Organizo em camadas. A raw é append-only, tudo texto, com o nome do arquivo e a hora da carga. O
> staging tem um modelo por tabela de origem, sem join: tipa, renomeia e deduplica. A primeira linha
> diz o grão. Toda deduplicação tem desempate: a carga mais recente ganha e, no empate, o nome do
> arquivo, para o resultado ser o mesmo em toda execução. Num treino com dados de marketing, um
> arquivo reenviado do Google Ads duplicava quatro linhas; o teste de unicidade no staging pega isso.
> E a data de negócio é a de São Paulo, não a UTC: 22% dos pedidos mudam de dia. No meu projeto
> Jobs Index é a mesma estrutura: staging, silver e gold, com testes em cada camada."

## Where this is in your own work

- **Jobs Index** (`remote-jobs-base-main/dbt/models/staging/`): four views, one per bronze source
  (`stg_events`, `stg_job_attributes`, `stg_job_state`, `stg_run_health`), explicit columns and types.
- **Dispatch macros:** Jobs Index switches DuckDB ↔ Databricks in `macros/cross_db.sql` (`default__` /
  `spark__`); the gym switches DuckDB ↔ Snowflake in `macros/to_brt_date.sql`. Same mechanism.
- **Lab incident 09** (`de-incident-lab/incidents/09-airflow-timezone-brt`): the time-zone trap in Airflow.

Log it: one row in `LOG.md`.
