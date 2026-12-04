{#
  The business day in São Paulo for a UTC timestamp. The SQL differs per engine, so dbt
  dispatches: for a DuckDB target it uses duckdb__to_brt_date, for any other (Snowflake)
  default__to_brt_date. São Paulo has been UTC-3 all year since 2019 (no daylight saving).
#}
{% macro to_brt_date(ts) %}{{ return(adapter.dispatch('to_brt_date')(ts)) }}{% endmacro %}

{# Snowflake: the 3-argument CONVERT_TIMEZONE reads ts as wall time in the source zone. #}
{% macro default__to_brt_date(ts) %}cast(convert_timezone('UTC', 'America/Sao_Paulo', {{ ts }}) as date){% endmacro %}

{# DuckDB: read the naive timestamp as UTC, then take its wall time in São Paulo. #}
{% macro duckdb__to_brt_date(ts) %}cast(timezone('America/Sao_Paulo', timezone('UTC', {{ ts }})) as date){% endmacro %}
