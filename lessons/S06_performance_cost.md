# S06 · Performance and cost: pruning, caches, size, spilling, the bill (≈ 45 min)

**Answers:** "A query is slow / the bill doubled: what do you look at?" · lab incident 22 (warehouse
cost spike) · "how does Snowflake work" follow-ups.
**Worksheet:** `snowflake/S06_performance_cost.sql`. **Needs:** S01. Uses Snowflake's sample data, not the gym's.

## 1. Understand (10 min)

- **Micro-partitions:** tables are stored in compressed chunks of ~16 MB, each with min/max per column.
  **Pruning** skips chunks whose range can't match the filter. It works when the data is naturally
  ordered by the filter column (loaded by date, filtered by date). A **clustering key** keeps a big
  table ordered by a column (it costs background credits; worth it on large tables with selective
  filters, rarely below hundreds of GB).
- **Three caches:** the **result cache** (same query, same data: no warehouse, 24 h), the warehouse's
  **local disk cache** (lost when it suspends), and **metadata** (`count(*)`, min/max).
- **Size:** each size doubles credits and roughly halves time for big scans and sorts: the same cost
  for a faster answer. For small queries, a bigger warehouse is just more expensive. **Concurrency**
  (many users) is solved by multi-cluster warehouses (scale out), not by size (scale up).
- **Spilling:** when a sort or join doesn't fit in memory, it writes to local then remote storage. In
  Query Profile, "bytes spilled" is the signal to size up or reduce the data first.
- **The bill:** warehouse credits (per second, 60 s minimum per start) + serverless features (Snowpipe,
  serverless tasks, clustering) + storage (Time Travel and Fail-safe keep old partitions too).

## 2. Do it (25 min)

Run the worksheet; after each query, open Query Profile. Note in `LOG.md`:

| Query | Write down |
|---|---|
| filter on `l_shipdate` (one month) | partitions scanned / total, seconds |
| filter with `like '%special requests%'` | partitions scanned / total, seconds |
| aggregate, run twice with the cache on | second run: QUERY RESULT REUSE? seconds |
| the same aggregate on SMALL (cache off) | seconds vs XS |
| sort by `l_comment` | bytes spilled (local / remote) |
| `warehouse_metering_history` (next day: it lags) | credits per day |

Your numbers are the result; the lesson is reading them. If the date filter scans most partitions too,
the table isn't stored in date order: that's a finding, not a failure.

## 3. Solve (10 min)

**E1.** Lab 22: a dashboard query scans 4,800 of 5,000 partitions every 30 minutes, filtering on
`posted_at`. Give three options, cheapest first.
**E2.** "Our dbt run takes 40 minutes on XS; should we use a Large?" What do you check first?

<details><summary>Answers</summary>

E1. (1) Make the result cacheable or precomputed: a dynamic table or materialized view with the daily
aggregate the dashboard needs, so it scans a small table. (2) Check how the table is loaded: if it's
rebuilt unordered, add an `order by posted_at` to the build (cheap natural clustering). (3) A clustering
key on `posted_at` (background cost) if the table is large and the filter is selective. Search
optimization is for point lookups, not ranges.

E2. Which models take the time (dbt's `run_results.json` or Query History by query tag), and why
(spilling? scanning everything because an incremental model full-refreshes? one model's fan-out?).
Fix the model first; then size up only the warehouse of the heavy models (dbt-snowflake's
`snowflake_warehouse` config per model), and compare credits, not only minutes.
</details>

## 4. Say it in 60 s (PT)

> "Primeiro eu abro o Query Profile: partições lidas sobre o total, bytes derramados em disco e onde o
> tempo foi. Se lê quase tudo, o filtro não está podando: ou a tabela não está ordenada por aquela
> coluna, ou o filtro não é seletivo; aí penso em pré-agregar, ordenar na carga ou, numa tabela grande,
> chave de clustering. Se derrama em disco, aumento o warehouse ou reduzo o dado antes do sort.
> Warehouse maior custa o dobro por hora mas termina na metade do tempo em consulta pesada; para
> concorrência é multi-cluster. E custo eu controlo com auto-suspend, timeout e resource monitor, e
> acompanho na WAREHOUSE_METERING_HISTORY."

Log it in `LOG.md` with your measured numbers.
