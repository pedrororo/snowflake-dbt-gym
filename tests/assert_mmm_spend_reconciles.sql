-- The weekly MMM table must hold exactly the daily spend of the same weeks: no fan-out, no loss.
-- Returns a row only when the totals differ (lesson D03).
with daily as (
    select sum(spend_brl) as spend_brl
    from {{ ref('fct_ad_spend_daily') }}
    where report_date between cast('2026-08-03' as date) and cast('2026-11-29' as date)
),

weekly as (
    select sum(spend_brl) as spend_brl from {{ ref('mart_mmm_weekly') }}
)

select daily.spend_brl as daily_spend, weekly.spend_brl as weekly_spend
from daily
cross join weekly
where abs(daily.spend_brl - weekly.spend_brl) > 0.01
