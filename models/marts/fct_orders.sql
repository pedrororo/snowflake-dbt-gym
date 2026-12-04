{{ config(
    materialized='incremental',
    unique_key='order_id',
    incremental_strategy=('merge' if target.type == 'snowflake' else 'delete+insert'),
    on_schema_change='append_new_columns'
) }}
-- Grain: one row per order, latest state. Lesson D05.
-- Incremental: a run reads only orders whose latest version arrived recently and replaces them by
-- order_id (MERGE on Snowflake, delete+insert on DuckDB).
--
-- The watermark is _loaded_at (when the row reached us), not order_date (when it happened):
-- an order placed on 11-25 but loaded on 11-30 is still picked up, and so is a refund of an
-- October order. The 3-day lookback covers loads that commit out of order; replacing by order_id
-- makes reading a row twice harmless. See the wrong watermark fail: make break-D05
select
    order_id,
    customer_id,
    ordered_at_utc,
    order_date,
    status,
    revenue_brl,
    utm_source,
    campaign_id,
    updated_at_utc,
    _loaded_at
from {{ ref('stg_orders') }}
{% if is_incremental() %}
  {% if var('d05_watermark', 'loaded_at') == 'event_time' %}
where order_date > (select max(order_date) from {{ this }})
  {% else %}
where _loaded_at > (select {{ dbt.dateadd('day', -3, 'max(_loaded_at)') }} from {{ this }})
  {% endif %}
{% endif %}
