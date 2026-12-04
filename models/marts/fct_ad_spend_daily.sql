-- Grain: one row per report_date × campaign_id, spend in BRL.
-- The channel comes from the campaign version valid on that day (a point-in-time join), so moving
-- T02 to paid_video on 2026-11-29 doesn't rewrite its earlier spend (lesson D04).
select
    s.report_date,
    s.campaign_id,
    s.platform,
    d.campaign_version_key,
    d.channel,
    s.currency,
    s.spend_original,
    s.spend_brl,
    s.impressions,
    s.clicks
from {{ ref('int_ad_spend_brl') }} as s
left join {{ ref('dim_campaign') }} as d
    on  d.campaign_id = s.campaign_id
    and s.report_date >= cast(d.valid_from as date)
    and s.report_date <  cast(d.valid_to as date)
