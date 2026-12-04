{{ config(tags=['trap']) }}
-- WRONG ON PURPOSE (lesson D03). Daily spend (grain: day × campaign) joined to orders (grain: one
-- order) on campaign and day, then summed: every order repeats its day's spend, so spend is
-- multiplied by the number of orders. The default selector skips this model; make check-D03
-- builds it and compares the totals.
select
    s.report_date,
    s.campaign_id,
    sum(s.spend_brl)  as spend_brl,
    count(o.order_id) as orders
from {{ ref('fct_ad_spend_daily') }} as s
left join {{ ref('fct_orders') }} as o
    on  o.campaign_id = s.campaign_id
    and o.order_date = s.report_date
group by 1, 2
