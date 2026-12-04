-- An incremental model must equal a full rebuild (lesson D05). stg_orders is the full truth (a
-- view over all of raw), so both must hold the same orders in the same state.
-- Returns the differences; any row is a bug.
with fct as (
    select order_id, status, revenue_brl, updated_at_utc from {{ ref('fct_orders') }}
),

stg as (
    select order_id, status, revenue_brl, updated_at_utc from {{ ref('stg_orders') }}
),

missing as (
    select * from stg
    except
    select * from fct
),

stale as (
    select * from fct
    except
    select * from stg
)

select 'missing or out of date in fct_orders' as problem, * from missing
union all
select 'stale or extra in fct_orders' as problem, * from stale
