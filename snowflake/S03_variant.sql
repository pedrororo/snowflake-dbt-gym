-- S03 · JSON in a VARIANT column, LATERAL FLATTEN, and schema drift. Lesson: lessons/S03_variant.md
-- Needs both batches on the stage (make sf-put BATCH=1 and BATCH=2). Lab incident 21 is the same story.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;
use schema gym.raw;

-- 1. One VARIANT column holds each JSON object as it came.
create table if not exists meta_insights (
    v variant,
    _file_name varchar,
    _loaded_at timestamp_ltz default current_timestamp()
);

copy into meta_insights (v, _file_name)
from (select $1, metadata$filename from @landing/batch_1/)
files = ('meta_insights.ndjson.gz')
file_format = (format_name = 'ndjson');

copy into meta_insights (v, _file_name)
from (select $1, metadata$filename from @landing/batch_2/)
files = ('meta_insights.ndjson.gz')
file_format = (format_name = 'ndjson');

select _file_name, count(*) from meta_insights group by 1 order by 1;   -- 135 and 15

-- 2. Read a path with ':' and cast it with '::'.
select
    v:campaign_id::varchar     as campaign_id,
    v:date_start::date         as report_date,
    v:spend::number(12, 2)     as spend,
    v:actions                  as actions
from meta_insights
limit 5;

-- 3. One row per element of the actions array: LATERAL FLATTEN. a.value is one action object.
select
    m.v:campaign_id::varchar        as campaign_id,
    m.v:date_start::date            as report_date,
    a.value:action_type::varchar    as action_type,
    a.value:value                   as raw_value,
    typeof(a.value:value)           as value_type
from meta_insights as m,
    lateral flatten(input => m.v:actions) as a
order by report_date desc, campaign_id
limit 20;
-- batch_1 sends "value": "3" (VARCHAR); batch_2 sends "value": 7 (INTEGER). Same field, new type.

-- 4. The drift detector: which top-level keys, with which types, in which file.
select m._file_name, f.key, typeof(f.value) as value_type, count(*) as row_count
from meta_insights as m,
    lateral flatten(input => m.v) as f
group by 1, 2, 3
order by 2, 1;
-- New in batch_2: attribution_setting.

select m._file_name, a.value:action_type::varchar as action_type, typeof(a.value:value) as value_type, count(*) as row_count
from meta_insights as m,
    lateral flatten(input => m.v:actions) as a
group by 1, 2, 3
order by 2, 1;
-- New in batch_2: omni_purchase, and purchase values became numbers.

-- 5. The trap: "sum everything that looks like a purchase" doubles once omni_purchase appears.
select
    m._file_name,
    sum(iff(a.value:action_type::varchar = 'purchase', a.value:value::number, 0))       as purchases,
    sum(iff(a.value:action_type::varchar like '%purchase%', a.value:value::number, 0))  as anything_like_purchase
from meta_insights as m,
    lateral flatten(input => m.v:actions) as a
group by 1
order by 1;
-- batch_1: 699 and 699. batch_2: 109 and 218.

-- 6. A typed view that survives this drift: explicit action names, TRY_ casts, the new key as a column.
create or replace view meta_actions_v as
select
    m.v:campaign_id::varchar                  as campaign_id,
    m.v:date_start::date                      as report_date,
    m.v:attribution_setting::varchar          as attribution_setting,   -- NULL in batch_1
    a.value:action_type::varchar              as action_type,
    try_to_number(a.value:value::varchar)     as action_count,           -- "3" and 3 both work; "n/a" gives NULL
    m._file_name,
    m._loaded_at
from meta_insights as m,
    lateral flatten(input => m.v:actions) as a
where a.value:action_type::varchar in ('link_click', 'add_to_cart', 'purchase');

select action_type, count(*) as row_count, sum(action_count) as total from meta_actions_v group by 1 order by 1;
