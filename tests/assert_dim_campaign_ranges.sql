-- SCD Type 2 invariants for dim_campaign (lesson D04). Returns the broken rows:
--   each version ends after it starts; the next version starts exactly when this one ends
--   (no gap, no overlap); exactly one current version per campaign.
with ordered as (
    select
        campaign_id,
        version_number,
        valid_from,
        valid_to,
        is_current,
        lead(valid_from) over (partition by campaign_id order by valid_from) as next_valid_from
    from {{ ref('dim_campaign') }}
)

select campaign_id, version_number, 'ends before it starts' as problem
from ordered
where valid_from >= valid_to

union all

select campaign_id, version_number, 'gap or overlap with the next version'
from ordered
where next_valid_from is not null and next_valid_from <> valid_to

union all

select campaign_id, null, 'not exactly one current version'
from ordered
group by campaign_id
having sum(case when is_current then 1 else 0 end) <> 1
