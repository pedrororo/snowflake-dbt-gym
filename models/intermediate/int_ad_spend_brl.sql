-- Grain: one row per report_date × campaign_id (same as stg_ad_spend: a 1-to-1 join keeps it).
-- meta_ads bills in USD: convert with the rate of that day, or the last one before it.
select
    s.report_date,
    s.platform,
    s.campaign_id,
    s.currency,
    s.spend                                                 as spend_original,
    case
        when s.currency = 'BRL' then s.spend
        else cast(s.spend * fx.rate_to_brl as decimal(14, 2))
    end                                                     as spend_brl,
    fx.rate_to_brl,
    s.impressions,
    s.clicks
from {{ ref('stg_ad_spend') }} as s
left join {{ ref('int_fx_daily') }} as fx
    on  fx.rate_day = s.report_date
    and fx.currency = s.currency
