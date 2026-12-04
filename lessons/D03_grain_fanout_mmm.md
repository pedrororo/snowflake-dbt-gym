# D03 · Grain, fan-out, the as-of FX rate, the MMM table (≈ 50 min)

**Answers:** "O que é granularidade? Me dá um exemplo de erro." · "Star schema ou OBT?" ·
"Conhece Marketing Mix Modeling?" · lab incidents 15 (fan-out) and 18 (OBT grain mix).
**Run first:** `make check-D03` (≈ 25 s).

## 1. Understand (15 min)

**Grain** is what one row means. Every model in the gym says it in its first line. Read the first
lines of `fct_ad_spend_daily.sql` (one row per day × campaign) and `fct_orders.sql` (one row per order).

**Fan-out.** Join two tables of different grain and the coarser one repeats once per row of the finer
one. `models/lessons/d03_fanout_wrong.sql` joins daily spend to orders on campaign and day, then sums
spend: a day with 9 orders counts its spend 9 times. No error, no NULL, just a bigger number. **Fix:**
bring both sides to the same grain first (count orders per day × campaign), then join.

**As-of rate.** The Central Bank publishes the USD rate on business days only. Meta bills in USD every
day, so a Saturday needs Friday's rate. `int_fx_daily.sql` builds one row per calendar day, carries the
last published date forward with a running `max()`, and joins back for the rate. Both engines also have
an `ASOF JOIN` (exercise E2). Of 127 calendar days, 41 use a carried rate.

**The MMM table.** A Marketing Mix Model (Meridian, Robyn, PyMC-Marketing) regresses sales on spend per
channel per week. It needs four things, and `mart_mmm_weekly.sql` gives them:
1. **A complete grid:** every week × every channel, with explicit zeros (`cross join`, then `left join`).
2. **One currency:** BRL, converted with the as-of rate.
3. **The channel as it was then:** the point-in-time join to `dim_campaign` (lesson D04).
4. **Missing is not zero:** TikTok sent nothing for 10–12 Sep. Those days aren't "zero spend"; they're
   unknown. `days_missing` and `has_reporting_gap` say so, so the modeller can impute or drop the week
   instead of learning "TikTok spend fell and sales didn't, so TikTok doesn't work".

**Star or OBT?** `fct_ad_spend_daily` + `dim_campaign` is a star: facts at one grain, descriptions in
dimensions, reusable for many questions. `mart_mmm_weekly` is a wide table (OBT) for one consumer, the
MMM tool. Both are right; mixing grains inside one wide table is the bug (lab 18).

## 2. Practise (10 min)

`make check-D03` prints:

| What | You should see |
|---|---|
| right vs fan-out spend | `484122.94` vs `2395754.72` (4.9 times) |
| FX, 4–8 Sep | 4 Sep 5.3741 (`false`); 5, 6, 7 Sep 5.3741 (`true`: weekend + Independence Day); 8 Sep 5.3858 |
| MMM, paid_social | week of 31 Aug: 14,098.78 · week of 7 Sep: **12,101.21**, `days_missing 3`, `has_reporting_gap true` |

Check by hand that the fan-out is a multiplication, not noise: pick one day and campaign, count its
orders, multiply its spend.

## 3. Solve (20 min)

**E1. Fix the fan-out.** Create `models/lessons/d03_fanout_fixed.sql`: same output columns as the wrong
model, but count orders per `order_date × campaign_id` in a CTE first. Run `dbt build -s d03_fanout_fixed`
and compare totals: spend must be 484,122.94.

<details><summary>Answer</summary>

```sql
-- Grain: one row per report_date × campaign_id. Orders are counted at that grain before the join.
with orders_per_day as (
    select order_date, campaign_id, count(*) as orders
    from {{ ref('fct_orders') }}
    group by 1, 2
)

select
    s.report_date,
    s.campaign_id,
    s.spend_brl,
    coalesce(o.orders, 0) as orders
from {{ ref('fct_ad_spend_daily') }} as s
left join orders_per_day as o
    on  o.campaign_id = s.campaign_id
    and o.order_date = s.report_date
```
Totals: spend 484,122.94, orders 4,568. (4,587 orders have a campaign; the other 19 fall on days with
no spend row: D02's warning.)
```bash
python scripts/q.py "select round(sum(spend_brl), 2), sum(orders) from dev_lessons.d03_fanout_fixed"
```
</details>

**E2. The as-of rate with `ASOF JOIN`.** Write the DuckDB version of `int_fx_daily` with
`ASOF LEFT JOIN`, and prove it equals the model: `except` both ways must return 0 rows.
Then write the Snowflake syntax from the docs ("ASOF JOIN", `MATCH_CONDITION`). You'll run it in S08.

<details><summary>Answer</summary>

DuckDB (run it with `python scripts/q.py "..."`):
```sql
with asof_version as (
    select c.date_day as rate_day, u.rate_to_brl, u.rate_date as last_rate_date
    from dev_intermediate.int_calendar as c
    asof left join (select rate_date, rate_to_brl from dev_staging.stg_fx_rates where currency = 'USD') as u
        on c.date_day >= u.rate_date
)
select count(*) as differences from (
    select rate_day, rate_to_brl, last_rate_date from asof_version
    except
    select rate_day, rate_to_brl, last_rate_date from dev_intermediate.int_fx_daily
)
```
Expected: `0`. Snowflake (it is also in `snowflake/S08_dbt_on_snowflake.sql`):
```sql
with usd as (
    select rate_date, rate_to_brl from gym.dev_staging.stg_fx_rates where currency = 'USD'
)
select c.date_day as rate_day, u.rate_to_brl, u.rate_date as last_rate_date
from gym.dev_intermediate.int_calendar as c
asof join usd as u
    match_condition (c.date_day >= u.rate_date)
order by 1
```
Snowflake's `ASOF JOIN` keeps every left row (NULLs when nothing matches). Why the gym's model uses the
running `max()` instead: it is the same SQL on both engines, and the question "what if the first days
have no rate?" stays visible (`rate_to_brl` NULL, tested by `not_null`).
</details>

**E3. Missing vs zero, in money.** Compute ROAS (revenue ÷ spend) per channel for the week of 7 Sep.
paid_social shows 1.62. Is that number right?

<details><summary>Answer</summary>

```bash
python scripts/q.py "select week_start, channel, spend_brl, revenue_brl,
  case when spend_brl > 0 then round(revenue_brl / spend_brl, 2) end as roas, days_missing
  from dev_marts.mart_mmm_weekly where week_start in (date '2026-08-31', date '2026-09-07') order by 2, 1"
```
No. The revenue counts TikTok orders on all 7 days, but the spend is missing for 3 of them, so ROAS is
overstated. Report it with the flag (`has_reporting_gap`), or leave TikTok out of that week's ROAS.
`case when spend_brl > 0` avoids dividing by zero; it doesn't fix missing data.
</details>

**E4. Star or OBT.** A product manager asks for one table with every order, its campaign and
that day's campaign spend, "so I can sum it in the BI tool". What do you build and what do you warn?

<details><summary>Answer</summary>

One row per order with the campaign's attributes is fine (the order is the grain). Daily spend on every
order row is the fan-out from E1: summing it in BI multiplies spend by orders. Either keep spend in its
own fact (star: `fct_ad_spend_daily`, joined in BI through the campaign and date dimensions), or give
the PM a table at day × campaign grain with spend and an order count, like E1. Say the grain out loud.
</details>

## 4. Rewrite blind (5 min)

Rewrite `int_fx_daily.sql` from memory: calendar, USD rates, running `max()` of the rate date, join
back. Run `dbt build -s int_fx_daily` (its unit test checks your weekend logic).

## 5. Say it in 60 s (PT)

> "Granularidade é o que uma linha significa, e eu escrevo isso na primeira linha de cada modelo. O
> erro clássico é o fan-out: juntar gasto diário com pedidos e somar o gasto. Cada pedido repete o
> gasto do dia; num treino meu, o total saiu 4,9 vezes maior, sem erro nenhum. A correção é agregar os
> pedidos no grão dia × campanha antes do join. Para o câmbio, uso a taxa do último dia útil, com um
> calendário e um as-of join. E para Marketing Mix Modeling a tabela semanal precisa de todas as
> semanas e canais, zeros explícitos, uma moeda só, e precisa separar zero de dado faltando: quando o
> TikTok não mandou o relatório, a semana vai marcada, não zerada."

## Where this is in your own work

- **Lab 15** (`de-incident-lab/incidents/15-model-fanout-double-count`) and **lab 18** (`18-model-obt-grain-mix`):
  the same fan-out, as an incident with a postmortem.
- **Jobs Index:** `gold_daily_lifecycle` separates "new postings" from coverage changes (a new source's
  jobs aren't new postings). That's the same idea as missing vs zero: a change in what you *measure*
  is not a change in what *happened*.

Log it: one row in `LOG.md`.
