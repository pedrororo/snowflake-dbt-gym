# S05 · Time Travel, UNDROP, clones, and what dbt's transient tables mean (≈ 35 min)

**Answers:** "Someone deleted production data: what do you do?" · lab incident 24 (accidental DELETE,
recovered with Time Travel) · "How do you give developers a copy of prod?"
**Worksheet:** `snowflake/S05_time_travel.sql`. **Needs:** S04's `orders_current`, created 5+ minutes ago.

## 1. Understand (10 min)

- **Time Travel:** every change keeps the previous micro-partitions for the retention period
  (`DATA_RETENTION_TIME_IN_DAYS`: default 1; up to 90 on Enterprise). Read the past with
  `AT (TIMESTAMP => ...)`, `AT (OFFSET => -seconds)` or `BEFORE (STATEMENT => '<query id>')`.
- **UNDROP** brings back a dropped table, schema or database within the retention period.
- **Fail-safe:** 7 more days after Time Travel, for **permanent** tables only, recoverable only by
  Snowflake support. Not a backup plan; a last resort.
- **Transient** tables: at most 1 day of Time Travel, no Fail-safe, cheaper storage. **dbt-snowflake
  creates tables as transient by default**: fine for models (rebuild them from raw), not for data that
  exists nowhere else.
- **Zero-copy clone:** `create ... clone ...` copies metadata, not data. Instant; storage is paid only
  for what changes afterwards. Combine with Time Travel: `clone ... before (statement => ...)`.

## 2. Do it (15 min)

| Step | Expected |
|---|---|
| set retention to 7 days | succeeds on Enterprise (Standard allows 1) |
| the accidental `delete` | 579 rows; 8,250 → 7,671 |
| `before (statement => $delete_qid)` | 8,250 |
| insert the deleted rows back | 8,250 again |
| clone before the delete | 8,250 in `orders_current_restored` |
| drop → `show tables history` → undrop | the table is back with its rows |
| clone the whole database, delete in the clone | the clone changes; the original doesn't |

## 3. Solve (10 min)

**E1.** Insert the rows back, or clone and swap? When would you pick each?
**E2.** Lab 24's timeline: deleted Friday 18:00, noticed Monday 09:00, the table had the default
retention of 1 day. Can Time Travel recover it? What can, and what do you change so it never depends
on luck again?
**E3.** After S08, run `show tables in schema gym.dev_snapshots`. If the snapshot table is transient,
why is that a problem and what's the dbt config?

<details><summary>Answers</summary>

E1. **Insert back** when you know exactly which rows were lost and the table kept changing since (other
writes stay). **Clone + swap** when the whole table is wrong (a bad update on every row) and nothing
valid was written after: one instant rename, and you keep the broken table for the postmortem.

E2. No: 63 hours > 24. If the table is permanent, Fail-safe (7 days) through Snowflake support, with no
promise on timing. If it's transient: gone; rebuild from the source. Change: retention 7+ days on tables
that matter, **least privilege** (the analyst had `GRANT ALL`; reading needs `SELECT` only), and deletes in
production through reviewed jobs, not worksheets.

E3. A snapshot holds history that exists nowhere else (D04). Transient means no Fail-safe and ≤1 day of
Time Travel: one bad `drop` and the history is gone for good. In `snapshots/snap_campaigns.yml`, add
`transient: false` to the config (and consider a longer retention on that schema).
</details>

## 4. Say it in 60 s (PT)

> "Primeiro, parar o que está escrevendo na tabela e descobrir o query ID do delete. Com Time Travel
> eu leio a tabela como estava antes daquele statement, com BEFORE STATEMENT, e escolho: reinserir só
> as linhas apagadas, se a tabela continuou recebendo dados, ou clonar a versão anterior e fazer SWAP,
> se ela toda ficou errada. Isso dentro da retenção: o padrão é um dia; tabela importante eu deixo com
> sete ou mais. Depois disso, só o Fail-safe, pelo suporte, e só para tabela permanente; as tabelas do
> dbt são transient por padrão. E corrijo a causa: o analista tinha GRANT ALL quando só precisava de
> SELECT."

Log it in `LOG.md`.
