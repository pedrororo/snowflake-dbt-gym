-- S08 · What dbt built on Snowflake, and how. Lesson: lessons/S08_dbt_on_snowflake.md
-- Run after `make sf-build` on your laptop (S02's batch-1 COPYs done), and again after batch 2.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;
use database gym;

-- 1. What dbt created: one schema per folder, prefixed with the target's schema (dev_).
show schemas in database gym;          -- raw, dev_staging, dev_intermediate, dev_marts, dev_snapshots, dev_dbt_test__audit
show views in schema gym.dev_staging;
show tables in schema gym.dev_marts;   -- column "kind": TRANSIENT (dbt-snowflake's default)

-- 2. The same numbers as DuckDB. After batch 1 only:
--    spend 484,122.94 (1,193 rows) · orders 7,987 (228 refunded) · mmm 478,289.65 (51 rows) · 12 versions
--    After batch 2:
--    spend 499,489.83 (1,217 rows) · orders 8,252 (234 refunded) · mmm 493,656.54 (51 rows) · 14 versions
select round(sum(spend_brl), 2) as spend_brl, count(*) as spend_rows from gym.dev_marts.fct_ad_spend_daily;
select count(*) as orders, count_if(status = 'refunded') as refunded from gym.dev_marts.fct_orders;
select round(sum(spend_brl), 2) as mmm_spend, count(*) as mmm_rows from gym.dev_marts.mart_mmm_weekly;
select count(*) as campaign_versions from gym.dev_marts.dim_campaign;

-- 3. What dbt sent to Snowflake. profiles.yml sets query_tag: snowflake_dbt_gym on every query.
select start_time, query_type, execution_status, round(total_elapsed_time / 1000, 1) as seconds,
       left(query_text, 120) as query_start
from table(information_schema.query_history(result_limit => 1000))
where query_tag = 'snowflake_dbt_gym'
order by start_time desc
limit 60;

-- After the batch-2 build: the incremental model's MERGE (lesson D05, exercise E4).
select start_time, query_text
from table(information_schema.query_history(result_limit => 1000))
where query_tag = 'snowflake_dbt_gym'
  and query_type = 'MERGE'
order by start_time desc
limit 3;

-- 4. The snapshot (lesson D04): T02 and M05 have two versions after batch 2.
select campaign_id, channel, daily_budget, dbt_valid_from, dbt_valid_to
from gym.dev_snapshots.snap_campaigns
where campaign_id in ('T02', 'M05')
order by 1, 4;

-- 5. The as-of rate with Snowflake's ASOF JOIN (lesson D03, exercise E2): it must match int_fx_daily.
with usd as (
    select rate_date, rate_to_brl from gym.dev_staging.stg_fx_rates where currency = 'USD'
),

asof_version as (
    select c.date_day as rate_day, u.rate_to_brl, u.rate_date as last_rate_date
    from gym.dev_intermediate.int_calendar as c
    asof join usd as u
        match_condition (c.date_day >= u.rate_date)
)

select count(*) as differences
from (
    select rate_day, rate_to_brl, last_rate_date from asof_version
    minus
    select rate_day, rate_to_brl, last_rate_date from gym.dev_intermediate.int_fx_daily
);   -- 0

-- 6. Freshness is green here: _loaded_at is the real load time (S02's default), not 28 Nov.
--    On your laptop: dbt source freshness --target snowflake
