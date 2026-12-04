-- One row per day, from the first FX rate (Mon 2026-07-27) to the last data day.
-- A model of its own, not inline SQL, so unit tests can replace it with a few rows.
select cast(date_day as date) as date_day
from (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2026-07-27' as date)",
        end_date="cast('2026-12-01' as date)"
    ) }}
) as spine
