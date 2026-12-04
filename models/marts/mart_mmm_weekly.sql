-- MMM input. Grain: one row per week × channel, for every week and channel, spend or not.
-- MMM tools (Meridian, Robyn, PyMC-Marketing) need complete weeks, explicit zeros, one currency,
-- and to know when a zero is really "the platform sent nothing" (an outage): that is unknown,
-- not zero. Lesson D03.
with weeks as (
    select distinct cast({{ dbt.date_trunc('week', 'date_day') }} as date) as week_start
    from {{ ref('int_calendar') }}
    where date_day between cast('2026-08-03' as date) and cast('2026-11-29' as date)
),

channels as (
    select distinct channel from {{ ref('dim_campaign') }}
),

spend as (
    select
        cast({{ dbt.date_trunc('week', 'report_date') }} as date) as week_start,
        channel,
        sum(spend_brl)   as spend_brl,
        sum(impressions) as impressions,
        sum(clicks)      as clicks
    from {{ ref('fct_ad_spend_daily') }}
    group by 1, 2
),

sales as (
    -- Last touch: a paid order counts for the channel of its utm campaign on the order's day.
    select
        cast({{ dbt.date_trunc('week', 'o.order_date') }} as date) as week_start,
        d.channel,
        count(*)           as orders,
        sum(o.revenue_brl) as revenue_brl
    from {{ ref('fct_orders') }} as o
    inner join {{ ref('dim_campaign') }} as d
        on  d.campaign_id = o.campaign_id
        and o.order_date >= cast(d.valid_from as date)
        and o.order_date <  cast(d.valid_to as date)
    where o.status = 'paid'
    group by 1, 2
),

platform_days as (
    select distinct platform, report_date from {{ ref('fct_ad_spend_daily') }}
),

platform_span as (
    select platform, min(report_date) as first_day, max(report_date) as last_day
    from platform_days
    group by 1
),

missing_days as (
    -- A day inside a platform's active span with no row at all: the platform sent nothing.
    select c.date_day, s.platform
    from {{ ref('int_calendar') }} as c
    inner join platform_span as s on c.date_day between s.first_day and s.last_day
    left join platform_days as p on p.platform = s.platform and p.report_date = c.date_day
    where p.report_date is null
),

gaps as (
    select
        cast({{ dbt.date_trunc('week', 'm.date_day') }} as date) as week_start,
        d.channel,
        count(distinct m.date_day) as days_missing
    from missing_days as m
    inner join {{ ref('dim_campaign') }} as d
        on  d.platform = m.platform
        and m.date_day >= cast(d.valid_from as date)
        and m.date_day <  cast(d.valid_to as date)
    group by 1, 2
)

select
    w.week_start,
    c.channel,
    coalesce(s.spend_brl, 0)       as spend_brl,
    coalesce(s.impressions, 0)     as impressions,
    coalesce(s.clicks, 0)          as clicks,
    coalesce(sa.orders, 0)         as orders,
    coalesce(sa.revenue_brl, 0)    as revenue_brl,
    coalesce(g.days_missing, 0)    as days_missing,
    coalesce(g.days_missing, 0) > 0 as has_reporting_gap
from weeks as w
cross join channels as c
left join spend as s  on s.week_start = w.week_start and s.channel = c.channel
left join sales as sa on sa.week_start = w.week_start and sa.channel = c.channel
left join gaps as g   on g.week_start = w.week_start and g.channel = c.channel
