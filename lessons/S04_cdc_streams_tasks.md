# S04 · CDC: streams, MERGE with dedup, tasks, and dynamic tables (≈ 60 min)

**Answers:** "CDC from a source database into Snowflake?" (with AWS DMS) · lab incident 20
(MERGE from a stream produces duplicates) · the "deletes are invisible" problem of lesson D05.
**Worksheet:** `snowflake/S04_cdc_streams_tasks.sql`. **Needs:** S02 (both batches on the stage).

## 1. Understand (15 min)

- **AWS DMS** copies a database in two phases: a **full load**, then **CDC** files where each row has an
  `Op` column (`I`, `U`, `D`) and a commit timestamp. `batch_2/orders_cdc_dms.csv` has that shape:
  265 inserts, 8 updates (one order twice), 2 deletes.
- **Stream:** a bookmark on a table. Selecting from it returns the rows changed since the bookmark; a
  committed DML statement that reads it moves the bookmark. `append_only = true` tracks inserts only
  (right for a landing table).
- **MERGE** applies the changes. Two rules: **one source row per key** (dedup on the commit time first),
  and handle `D` with `when matched and op = 'D' then delete`.
- **Task:** runs SQL on a schedule; `when system$stream_has_data(...)` skips runs with nothing to do
  (no warehouse start). Tasks are created suspended; `resume` starts the schedule.
- **Dynamic table:** the declarative alternative. You write the `select` that defines the result and a
  `target_lag`; Snowflake refreshes it. Less code, less control over how it's applied.

## 2. Do it (25 min)

| Step | Expected |
|---|---|
| `orders_current` from batch 1 | 7,987 rows |
| COPY the CDC file; stream by op | `D 2 2` · `I 265 265` · `U 8 7` |
| broken MERGE | error **100090** `Duplicate row detected during DML action`; stream still 275 |
| fixed MERGE | 265 inserted · 7 updated · 2 deleted; stream 0; **8,250** orders |
| spot check | O006188 refunded · O006864 paid (15:40 beat 10:05) · QA0001 gone |
| task + manual change + `execute task` | `task_history` SUCCEEDED; O000002 refunded |
| `alter task ... suspend` | `show tasks`: suspended |

## 3. Solve (20 min)

**E1.** The broken MERGE failed loudly here. In lab 20 the same mistake produced *duplicates* with no
error. What's the difference in the data?
**E2.** `orders_current` has 8,250 orders; dbt's `fct_orders` (D05, S08) has 8,252. Which is right, and why?
**E3.** Write `orders_current` as a dynamic table: batch 1 plus all CDC rows, latest change per order,
deletes removed. Check it has 8,250 rows, then suspend or drop it.
**E4.** Say the whole path from a PostgreSQL/Oracle source to a tested model in Snowflake.

<details><summary>Answers</summary>

E1. A key that is **already in the target** with two source rows → `WHEN MATCHED` is ambiguous →
Snowflake errors (`ERROR_ON_NONDETERMINISTIC_MERGE` is on by default). A **new** key with two source
rows (created at 09:00, edited at 11:00, both in one batch) → `WHEN NOT MATCHED` inserts both → silent
duplicates. Same fix for both: one row per key before the MERGE.

E2. 8,250 is right: the CDC file carries the two deletes (QA0001, QA0002). `fct_orders` reads an extract
by `updated_at`, which never sees a deleted row, so the two test orders live on there (D05, E3).

E3.
```sql
create or replace dynamic table orders_current_dt
    target_lag = '60 minutes'
    warehouse = gym_wh
as
with changes as (
    select order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at,
           'I' as op, updated_at as commit_ts
    from gym.raw.orders
    where _file_name like 'batch_1/%'
    union all
    select order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at,
           op, commit_ts
    from gym.raw.orders_cdc
)
select order_id, customer_id, ordered_at::timestamp_ntz as ordered_at, status,
       revenue_brl::number(12, 2) as revenue_brl, utm_source, utm_campaign, updated_at::timestamp_ntz as updated_at
from changes
qualify row_number() over (partition by order_id order by commit_ts desc) = 1
    and op <> 'D';

select count(*) from orders_current_dt;          -- 8,250
alter dynamic table orders_current_dt suspend;   -- or: drop dynamic table orders_current_dt;
```
(`commit_ts` and `updated_at` are text in the same `YYYY-MM-DD HH:MI:SS` format, so text order is time order.)

E4. DMS task: full load + ongoing CDC to S3 as Parquet, with `Op` and the commit timestamp (add the
transaction sequence column for ties) → Snowpipe (auto-ingest) into a raw CDC table → stream + task
`MERGE` with dedup per key and delete handling into a current-state table (or a dynamic table) → dbt
sources on it, freshness, tests. Watch: ordering (commit time + sequence), deletes, schema changes on
the source (DMS adds columns), and the full-load/CDC handover.
</details>

## 4. Say it in 60 s (PT)

> "CDC com DMS: full load mais mudanças contínuas no S3, cada linha com a operação, insert, update ou
> delete, e o horário do commit. No Snowflake, Snowpipe carrega numa tabela raw só de inserção; um
> stream marca o que chegou; uma task roda um MERGE. O MERGE precisa de uma linha por chave, a última
> pelo commit, e trata o delete. Sem isso, um pedido alterado duas vezes no mesmo lote vira erro, se
> já existe, ou duplicata silenciosa, se é novo. Treinei isso com um arquivo no formato do DMS: 265
> inserts, 7 updates e 2 deletes. E comparei com o modelo incremental por updated_at, que não vê os
> deletes: ficou com dois pedidos a mais."

Log it in `LOG.md`.
