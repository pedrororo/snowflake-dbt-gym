-- Grain: one row per calendar day, USD to BRL.
-- There is no rate on weekends and Brazilian holidays: use the last published one (an as-of rate).
-- Portable on DuckDB and Snowflake: a running MAX of the rate date ignores the NULL days, then we
-- join back for the rate. (Both engines also have ASOF JOIN, with different syntax: lesson D03.)
with calendar as (
    select date_day as rate_day from {{ ref('int_calendar') }}
),

usd as (
    select rate_date, rate_to_brl from {{ ref('stg_fx_rates') }} where currency = 'USD'
),

marked as (
    select
        c.rate_day,
        max(u.rate_date) over (order by c.rate_day rows between unbounded preceding and current row) as last_rate_date
    from calendar as c
    left join usd as u on u.rate_date = c.rate_day
)

select
    m.rate_day,
    'USD'                           as currency,
    u.rate_to_brl,
    m.last_rate_date,
    m.rate_day <> m.last_rate_date  as is_carried_forward
from marked as m
left join usd as u on u.rate_date = m.last_rate_date
