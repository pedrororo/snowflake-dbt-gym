-- Grain: one row per campaign, its latest extracted state. raw.campaigns keeps every extraction.
-- The snapshot (snapshots/snap_campaigns.yml) turns these states into history (lesson D04).
select
    campaign_id,
    platform,
    campaign_name,
    channel,
    objective,
    cast(daily_budget as decimal(12, 2)) as daily_budget,
    owner,
    cast(updated_at as timestamp)        as updated_at,
    _loaded_at
from {{ source('raw', 'campaigns') }}
qualify row_number() over (partition by campaign_id order by _loaded_at desc) = 1
