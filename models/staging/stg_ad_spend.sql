-- Grain: one row per report_date × campaign_id.
-- raw.ad_spend is append-only: a day can arrive twice (a re-sent file) or be restated in a later
-- batch. Keep the most recent load; ties (same batch) break on the file name, so the result is
-- the same on every run. Lesson D01; `make break-D01` turns the dedup off.
with typed as (
    select
        cast(report_date as date)      as report_date,
        platform,
        campaign_id,
        upper(currency)                as currency,
        cast(spend as decimal(12, 2))  as spend,
        cast(impressions as integer)   as impressions,
        cast(clicks as integer)        as clicks,
        _file_name,
        _loaded_at
    from {{ source('raw', 'ad_spend') }}
)

select *
from typed
{% if var('d01_dedup', true) %}
qualify row_number() over (
    partition by report_date, campaign_id
    order by _loaded_at desc, _file_name desc
) = 1
{% endif %}
