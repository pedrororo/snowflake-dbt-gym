-- Grain: one row per order, its latest state. raw.orders gets every new or changed order in each
-- batch, so an order can appear several times.
-- ordered_at is UTC; order_date is the business day in São Paulo (macros/to_brt_date.sql).
-- An order at 23:30 in São Paulo is 02:30 UTC the next day: lesson D01.
with typed as (
    select
        order_id,
        customer_id,
        cast(ordered_at as timestamp)                       as ordered_at_utc,
        {{ to_brt_date('cast(ordered_at as timestamp)') }}  as order_date,
        status,
        cast(revenue_brl as decimal(12, 2))                 as revenue_brl,
        utm_source,
        utm_campaign                                        as campaign_id,
        cast(updated_at as timestamp)                       as updated_at_utc,
        _loaded_at
    from {{ source('raw', 'orders') }}
)

select *
from typed
qualify row_number() over (partition by order_id order by updated_at_utc desc, _loaded_at desc) = 1
