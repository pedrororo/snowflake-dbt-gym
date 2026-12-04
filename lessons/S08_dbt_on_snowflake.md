# S08 · The same dbt project on Snowflake (≈ 50 min)

**Answers:** the common ask (dbt + Snowflake) · "Have you run dbt on Snowflake?" (after this, yes, on a
trial) · the bridge to your Jobs Index, which runs the same models on DuckDB and Databricks.
**Worksheet:** `snowflake/S08_dbt_on_snowflake.sql`. **Needs:** S01 (`make sf-debug` passes) and S02
batch 1 loaded. Batch 2 comes in the middle of this lesson.

## 1. Understand (10 min)

What changes when the target is Snowflake, and what doesn't:
- **`profiles.yml` → `snowflake`:** account and user from environment variables, key-pair sign-in,
  role `gym_developer`, warehouse `gym_wh`, database `gym`, schema `dev`, `query_tag: snowflake_dbt_gym`.
- **The models don't change.** Two places switch per engine: `macros/to_brt_date.sql` (dispatch:
  `default__` is the Snowflake SQL) and `fct_orders`'s `incremental_strategy` (`merge` on Snowflake).
- **Materializations on Snowflake:** views are views; tables are **transient** by default (S05);
  incremental runs a `MERGE`; snapshots run a `MERGE` into the snapshot table.
- **`query_tag`** marks every query dbt sends, so cost and history can be filtered per project.

## 2. Do it (30 min)

1. Morning 1 on Snowflake (S02 batch 1 loaded):
   ```bash
   source .env.snowflake
   make sf-build            # dbt build --target snowflake
   ```
   Expected: the same summary as `make day1` (`PASS=47 WARN=2`), slower (a warehouse starts).
2. Run worksheet sections 1–2. Batch-1 numbers must match DuckDB: spend **484,122.94** (1,193 rows),
   orders **7,987** (228 refunded), MMM **478,289.65** (51 rows), **12** campaign versions.
3. Morning 2: `make sf-put BATCH=2`, run S02's section 9, then `make sf-build` again.
4. Sections 2–4 again: spend **499,489.83** (1,217 rows), orders **8,252** (234 refunded), MMM
   **493,656.54**, **14** versions; T02 and M05 have two snapshot versions. Section 3 shows dbt's `MERGE`.
5. Section 5: the `ASOF JOIN` version of the FX rate returns `0` differences.
6. `dbt source freshness --target snowflake`: green, because `_loaded_at` is the real load time here.

## 3. Solve (10 min)

**E1.** Find `fct_orders`'s MERGE in section 3 and compare it with your S04 MERGE. What does dbt's
version not do, and why is that fine here?
**E2.** Is the snapshot table transient (`show tables in schema gym.dev_snapshots`, column "kind")? If
it is, make it permanent (S05, E3) and confirm.
**E3.** One line for your CV/LinkedIn after this lesson, true and specific.

<details><summary>Answers</summary>

E1. dbt's MERGE matches on `order_id` and updates or inserts; it has **no dedup and no delete branch**.
Dedup isn't needed because `stg_orders` already returns one row per order (the QUALIFY in staging), and
deletes never reach it (the extract has none: D05, E3). If the source were CDC, you'd model the
`Op = 'D'` rows in dbt (a `deleted` flag, or the S04 pattern outside dbt).

E2. In `snapshots/snap_campaigns.yml`, under `config:`, add `transient: false`. A table's type is set
when it's created, so drop the snapshot table first (you lose its history; in the gym you rebuild it by
replaying the two batches), then `dbt snapshot --target snowflake` and `show tables` → kind `TABLE`.
If dbt already created it as a permanent table, write that in `LOG.md`: checking beats assuming.

E3. For example: "Ran the same dbt project (staging → marts, SCD2 snapshot, incremental MERGE, unit and
singular tests) on DuckDB and on Snowflake, with COPY INTO loads, CDC via streams + MERGE, and
masking policies, on a Snowflake trial." Only write what you did; "trial" stays in the sentence.
</details>

## 4. Say it in 60 s (PT)

> "Rodei o mesmo projeto dbt em DuckDB e em Snowflake. O que muda é pouco: o profile, com autenticação
> por chave e query tag; uma macro com dispatch para o fuso horário; e a estratégia incremental, MERGE
> no Snowflake. Conferi que os números batem nos dois motores, nas duas cargas: gasto, pedidos,
> snapshot. E vi o que o dbt gera: tabelas transient por padrão, o que é bom para modelo mas não para
> snapshot, que guarda histórico que não existe em outro lugar; então snapshot vai como tabela
> permanente. No Jobs Index eu já fazia isso com DuckDB e Databricks."

Log it in `LOG.md`. Then pick the capstone in `README.md`.
