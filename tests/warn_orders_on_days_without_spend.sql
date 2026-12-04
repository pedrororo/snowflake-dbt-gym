{{ config(severity='warn', store_failures=true) }}
-- A warning, not an error (lesson D02): orders attributed to a campaign on a day its platform
-- reported no spend. Expected during the tiktok_ads outage (2026-09-10..12): the ads ran, the
-- report never came. Investigate; don't block the run. Failing rows are stored in the
-- dev_dbt_test__audit schema (store_failures).
select o.order_id, o.order_date, o.campaign_id
from {{ ref('fct_orders') }} as o
left join {{ ref('fct_ad_spend_daily') }} as s
    on  s.campaign_id = o.campaign_id
    and s.report_date = o.order_date
where o.campaign_id is not null
  and s.campaign_id is null
