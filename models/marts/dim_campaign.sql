-- SCD Type 2 dimension: one row per campaign version, read from the snapshot (lesson D04).
-- Point in time: a version is valid on day D when valid_from <= D < valid_to.
--
-- A snapshot only knows what it has seen. Its first version of a campaign starts at the campaign's
-- updated_at (G03: 2026-10-01), but spend exists since August. Choice made here: stretch each
-- campaign's first version back to 1900-01-01, so every spend day finds a version. The earlier
-- state is unknown; we assume it was the first one we saw. Say this choice out loud in a review.
with versions as (
    select
        *,
        row_number() over (partition by campaign_id order by dbt_valid_from) as version_number
    from {{ ref('snap_campaigns') }}
)

select
    {{ dbt_utils.generate_surrogate_key(['campaign_id', 'dbt_valid_from']) }} as campaign_version_key,
    campaign_id,
    version_number,
    platform,
    campaign_name,
    channel,
    objective,
    daily_budget,
    owner,
    case when version_number = 1 then cast('1900-01-01' as timestamp) else dbt_valid_from end as valid_from,
    dbt_valid_to                                                              as valid_to,
    dbt_valid_to = cast('9999-12-31' as timestamp)                            as is_current
from versions
