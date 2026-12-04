# D05 · Incremental models: watermark, lookback, late data, deletes (≈ 50 min)

**Answers:** "Modelo incremental: como funciona e o que dá errado?" · lab incident 23
(late data and the watermark) · the incremental SCD2 model of your Jobs Index.
**Run first:** `make check-D05` (≈ 30 s), then `make break-D05` (≈ 30 s).

## 1. Understand (15 min)

Read `models/marts/fct_orders.sql` first. An incremental model:
- **First run** (or `--full-refresh`): builds the whole table, like `materialized='table'`.
- **Later runs:** `is_incremental()` is true, so the `where` inside `{% if is_incremental() %}` applies
  and only new or changed rows are selected. `{{ this }}` is the table as it is now.
- **`unique_key='order_id'`:** the selected rows *replace* their old versions. On Snowflake dbt runs a
  `MERGE`; on DuckDB a `delete` + `insert` (look at `target/run/gym/models/marts/fct_orders.sql` after
  `make day2`). Without `unique_key` it only appends, and every changed order becomes a duplicate.
- **`on_schema_change`:** what to do when the select gains a column (`append_new_columns` here;
  the default `ignore` silently drops it).

**The watermark decides correctness.** Which column says a row is "new"?
- **Load time** (`_loaded_at`, when the row reached us): right. A refund of a 9 Nov order arrives on
  29 Nov; its load time is new, so it's picked up.
- **Event time** (`order_date`, when it happened): wrong for this table. The refund has an old
  `order_date`, so `order_date > max(order_date)` never sees it. Neither do late orders, nor the rest
  of the last day (orders of 28 Nov that arrived after the first batch).

**The lookback** (`max(_loaded_at) - 3 days`) covers loads that commit out of order (two loaders, a
retry). Reading a row twice is harmless because `unique_key` replaces it. Notice the cost here: batch 1
arrived in one load, so on day 2 the lookback re-reads all of it (8,252 rows instead of 272). With
months of daily loads, 3 days is a small slice.

**Deletes are invisible.** The source extract is "rows whose `updated_at` changed". A row deleted at
the source has no new `updated_at`: QA0001 and QA0002 were deleted on 29 Nov and are still in
`fct_orders`. Fixes: read a change log with delete events (CDC, S04), or reconcile keys against a
periodic full extract.

**The test that keeps it honest:** `tests/assert_fct_orders_matches_staging.sql`. An incremental model
must equal a full rebuild; `stg_orders` is the full truth, so compare both ways with `except`.

## 2. Practise (10 min)

`make check-D05`:

| When | orders | refunded | last order_date |
|---|---|---|---|
| day 1 | 7,987 | 228 | 2026-11-28 |
| day 2 (incremental run) | 8,252 | 234 | 2026-11-29 |

Then six old orders that changed on 29 Nov. Read each one:
- `O006188` ordered 9 Nov, **refunded**, updated 29 Nov 07:57: a refund of an old order.
- `O006864` **paid**, updated 15:40: refunded at 10:05, then the refund was reversed. The latest state
  wins. (Its UTC time is 20 Nov 00:58, so its São Paulo date is 19 Nov: D01 again.)
- `O007592` ordered 25 Nov, arrived 29 Nov: a late order.

`make break-D05` builds day 2 with the watermark on `order_date` (`--vars '{d05_watermark: event_time}'`).
Expected: `FAIL 156 assert_fct_orders_matches_staging`, 5 downstream nodes skipped, then the full
refresh repairs it.

## 3. Solve (20 min)

**E1. Explain the 156.** Break them down before opening the answer. Hint: the test returns rows "missing
or out of date" and rows "stale or extra".

<details><summary>Answer</summary>

| Rows | Why the event-time watermark missed them |
|---|---|
| 107 | orders **of 28 Nov** that arrived in batch 2: `order_date > '2026-11-28'` excludes the rest of the watermark day |
| 35 | **late orders** of 25–27 Nov |
| 7 | **updated** old orders (6 refunds, 1 reversal): their new state is missing... |
| 7 | ...and their old state is still there (stale) |

107 + 35 + 7 + 7 = 156. The watermark read only 123 rows (orders of 29 Nov). The query behind the table
(run after `make day1` and `python scripts/load_raw_duckdb.py 2`, before any build):
```bash
python scripts/q.py "with b2 as (select s.*, f.order_id is not null as existed from dev_staging.stg_orders s
  left join dev_marts.fct_orders f using (order_id)
  where s._loaded_at > (select max(_loaded_at) from dev_marts.fct_orders))
  select case when order_date > date '2026-11-28' then 'read' when existed then 'update missed'
  else 'new order missed' end as kind, order_date = date '2026-11-28' as on_watermark_day, count(*)
  from b2 group by all order by 1, 2"
```
</details>

**E2. Size the lookback.** After `make day1` and `python scripts/load_raw_duckdb.py 2` (no build yet),
count how many orders each rule would read: `_loaded_at` with a 3-day lookback, `_loaded_at` with no
lookback, `order_date`.

<details><summary>Answer</summary>

```bash
python scripts/q.py "select
  (select count(*) from dev_staging.stg_orders where _loaded_at > (select max(_loaded_at) - interval 3 day from dev_marts.fct_orders)) as lookback_3d,
  (select count(*) from dev_staging.stg_orders where _loaded_at > (select max(_loaded_at) from dev_marts.fct_orders)) as lookback_0,
  (select count(*) from dev_staging.stg_orders where order_date > (select max(order_date) from dev_marts.fct_orders)) as event_time"
```
8,252 · 272 · 123. Lookback 0 reads exactly batch 2 (265 new + 7 updated) and is correct *here*, because
loads arrive in order. The 3-day lookback costs more and survives out-of-order loads. Event time is
cheapest and wrong.
</details>

**E3. Deletes.** After `make day2`, show that QA0001 and QA0002 are still in `fct_orders`. Then write
down two ways to remove them, with one downside each.

<details><summary>Answer</summary>

`python scripts/q.py "select order_id, status, utm_source from dev_marts.fct_orders where order_id like 'QA%'"` → 2 rows.
(1) **CDC** with an `Op` column (`D` = delete) and a `MERGE ... WHEN MATCHED AND op = 'D' THEN DELETE`
(S04 does it): exact, but you need log-based CDC (DMS, Debezium). (2) **Key reconciliation**: a periodic
full extract of the keys only, then delete what's no longer there: simple, but deletes show up only
at the next full extract. A third, the most common in practice: a `deleted_at` column at the source
(soft delete), so the delete is just another update.
</details>

**E4. Read what dbt ran.** After `make day2`, open `target/run/gym/models/marts/fct_orders.sql`. Explain
both statements and the temporary table. Then predict what the Snowflake version looks like (you'll see
it in S08).

<details><summary>Answer</summary>

dbt first creates `fct_orders__dbt_tmp...` from the model's select (the incremental rows), then
`delete from fct_orders where order_id in (select order_id from tmp)` and `insert into fct_orders select
... from tmp`. On Snowflake, with `incremental_strategy='merge'`: one `merge into fct_orders using
(...tmp...) on order_id = ... when matched then update set ... when not matched then insert ...`. Same
result, one statement.
</details>

**E5. Would `microbatch` fit?** dbt 1.9+ has `incremental_strategy='microbatch'` with `event_time`,
`batch_size='day'` and a `lookback`. Would it work for `fct_orders`? Two sentences.

<details><summary>Answer</summary>

Not as is: microbatch reprocesses whole days of **event time**, so a refund of an October order (event
time October) is outside any recent batch, the same trap as `break-D05`. It fits immutable events
(clicks, page views, spend rows) where late data means "a few days late"; for "latest state of an
entity" (orders change status for weeks) use `merge` on a load-time watermark.
</details>

## 4. Rewrite blind (5 min)

Rewrite `fct_orders.sql` from memory: the `config` block (materialization, unique key, strategy per
engine, schema change) and the `is_incremental()` filter on `_loaded_at` with the lookback.
Then `make check-D05` and `make break-D05`.

## 5. Say it in 60 s (PT)

> "No incremental, a primeira execução constrói tudo e as próximas leem só o que é novo, com
> is_incremental(), e substituem pela unique_key: MERGE no Snowflake, delete+insert no DuckDB. O que
> mais dá errado é a marca d'água. Se filtro pela data do evento, perco pedido atrasado, estorno de
> pedido antigo e o resto do último dia. Num treino, isso deu 156 linhas erradas sem nenhum erro de
> execução. Então filtro pela hora da carga, com uma janela de três dias para cargas fora de ordem; ler
> duas vezes não faz mal porque a chave substitui. Tenho um teste que compara o incremental com o
> rebuild completo. E deleção física não aparece num extrato por updated_at: para isso, CDC com a
> operação de delete, ou reconciliação de chaves."

## Where this is in your own work

- **Jobs Index** `silver_job_history_scd2.sql`: incremental on **event time** (`event_at > max(valid_from)`),
  safe there because each pipeline run's events arrive together and in order. When a run arrives late
  (a backfill), the test `scd2_covers_every_run` fails and the fix is `--full-refresh`. Same problem as
  this lesson, handled with a test instead of a lookback. Be ready to explain why that's acceptable
  there (runs are ordered; backfills are rare and deliberate).
- `macros/cross_db.sql` → `replace_strategy()`: `merge` on Databricks, `delete+insert` on DuckDB, the
  same switch as `fct_orders` here.
- **Lab 23** (`de-incident-lab/incidents/23-snowflake-late-data-watermark`): this lesson as an incident,
  14% of a week's rows missing, no failed run.

Log it: one row in `LOG.md`.
