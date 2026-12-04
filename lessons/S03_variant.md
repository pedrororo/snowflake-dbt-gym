# S03 · JSON in VARIANT, FLATTEN, and schema drift (≈ 40 min)

**Answers:** "How do you handle semi-structured data / API responses in Snowflake?" · lab incident 21
(VARIANT schema drift breaks a view) · the "schema drift" part of any ingestion question.
**Worksheet:** `snowflake/S03_variant.sql`. **Needs:** S02 done and both batches on the stage.

## 1. Understand (10 min)

- **VARIANT** holds any JSON value. Load each object as it came; decide the columns later.
- **Paths and casts:** `v:campaign_id::varchar`, `v:actions[0]:value`. A path that doesn't exist
  returns NULL; a cast that can't work fails the query (`::number` on an object), while `TRY_TO_NUMBER`
  returns NULL.
- **`LATERAL FLATTEN(input => v:actions)`** gives one row per array element (`a.value`) or per object
  key (`f.key`, `f.value`). **`TYPEOF`** tells you what a value is.
- **Drift comes in three kinds**, and the gym's Meta file has all three between batch 1 and batch 2:
  1. a **new key** (`attribution_setting`): silent; your typed view just doesn't have it;
  2. a **type change** (`"value": "3"` → `7`): `::number` handles both here, but a hard cast on a field
     that becomes an object fails every query (lab 21);
  3. a **new element** (`omni_purchase`): silent and the most dangerous, because a sum "of everything
     like purchase" doubles.

## 2. Do it (15 min)

| Step | Expected |
|---|---|
| load | 135 rows (batch 1) + 15 (batch 2) |
| FLATTEN | `value_type` VARCHAR in batch 1, INTEGER in batch 2 |
| drift detector (keys per file) | `attribution_setting` only in batch 2 |
| action types per file | `omni_purchase` only in batch 2 |
| the trap | batch 1: 699 and 699 · batch 2: **109 and 218** |
| `meta_actions_v` | three action types, numbers from both batches |

## 3. Solve (15 min)

**E1.** Meta restated 26 Nov in batch 2. Write the dedup that keeps one row per campaign × day, the
latest load. How many rows remain?
**E2.** Turn the drift detector into an alert: list the keys in the newest file that no earlier file had.
**E3.** In lab 21, `salary` changes from a number to `{"min": 9000, "max": 12000, "currency": "BRL"}`.
Write the line that reads both shapes.

<details><summary>Answers</summary>

E1.
```sql
select *
from meta_insights
qualify row_number() over (
    partition by v:campaign_id::varchar, v:date_start::date
    order by _loaded_at desc, _file_name desc
) = 1;
```
**145** rows: 135 + 15, minus the 5 rows of 26 Nov that batch 2 replaced. The same rule as `stg_ad_spend` (D01).

E2.
```sql
with keys as (
    select distinct m._file_name, f.key
    from meta_insights as m, lateral flatten(input => m.v) as f
),
latest as (
    select max(_file_name) as file_name from meta_insights
)
select key
from keys
where _file_name = (select file_name from latest)
  and key not in (select key from keys where _file_name <> (select file_name from latest));
```
→ `attribution_setting`. Run it after each load; a non-empty result is a message to the team, not a failure.

E3.
```sql
iff(is_object(payload:salary), payload:salary:min::number, try_to_number(payload:salary::varchar)) as salary_min
```
An object gives its `min`; a number (or a number sent as text) gives itself; anything else gives NULL.
The view no longer fails because of one row.
</details>

## 4. Say it in 60 s (PT)

> "JSON eu carrego numa coluna VARIANT do jeito que veio, e a tipagem fica numa view ou no staging do
> dbt: caminho com dois-pontos, cast com dois-dois-pontos, FLATTEN para arrays. Schema drift vem de
> três jeitos: chave nova, que passa em silêncio; mudança de tipo, que pode derrubar todas as queries
> se o cast for rígido, então uso TRY_TO_NUMBER; e elemento novo num array, que pode dobrar uma soma.
> Num treino, a Meta passou a mandar omni_purchase junto com purchase, e somar tudo que parecia compra
> dobrava o número. Por isso listo as ações explicitamente e rodo um detector de chaves novas a cada
> carga."

Log it in `LOG.md`.
