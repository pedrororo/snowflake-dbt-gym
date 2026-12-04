-- Grain: one row per rate_date × currency, in BRL per 1 unit of the currency.
-- Published on business days only (like the Central Bank's PTAX): nothing on weekends and holidays.
select
    cast(rate_date as date)             as rate_date,
    upper(currency)                     as currency,
    cast(rate_to_brl as decimal(10, 4)) as rate_to_brl
from {{ source('raw', 'fx_rates') }}
qualify row_number() over (partition by rate_date, currency order by _loaded_at desc) = 1
