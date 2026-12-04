-- S02 · Load the gym's files: file formats, an internal stage, COPY INTO. Lesson: lessons/S02_load.md
-- First put the files on the stage. From the gym folder on your laptop (PUT doesn't run in Snowsight):
--     make sf-put BATCH=1
-- or in Snowsight: Data > Add data > Load files into a stage > GYM.RAW.LANDING, path batch_1/.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;
use schema gym.raw;

-- 1. How to read the files. Everything stays text in raw ("as received"); an empty field is NULL.
create file format if not exists csv_header
    type = csv
    skip_header = 1
    field_optionally_enclosed_by = '"'
    empty_field_as_null = true
    comment = 'gym CSVs: one header line, commas, optional double quotes';

create file format if not exists ndjson
    type = json
    comment = 'one JSON object per line (meta_insights.ndjson, lesson S03)';

-- 2. The internal stage. (On AWS you'd create an external stage on S3: lessons/S02_load.md.)
create stage if not exists landing
    file_format = (format_name = 'csv_header')
    comment = 'gym files: make sf-put BATCH=N puts data/batch_N here';

list @landing;   -- after make sf-put BATCH=1: 8 files under batch_1/, each .gz (PUT compresses them)

-- 3. Query a staged file before loading it. $1, $2... are column positions.
select $1 as rate_date, $2 as currency, $3 as rate_to_brl, metadata$filename as file_name
from @landing/batch_1/fx_rates.csv.gz (file_format => 'csv_header')
limit 5;

-- 4. The raw tables: the file's columns as text, then where and when each row came from.
create table if not exists ad_spend (
    report_date varchar, platform varchar, campaign_id varchar, currency varchar,
    spend varchar, impressions varchar, clicks varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);
create table if not exists campaigns (
    campaign_id varchar, platform varchar, campaign_name varchar, channel varchar, objective varchar,
    daily_budget varchar, owner varchar, updated_at varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);
create table if not exists orders (
    order_id varchar, customer_id varchar, ordered_at varchar, status varchar, revenue_brl varchar,
    utm_source varchar, utm_campaign varchar, updated_at varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);
create table if not exists fx_rates (
    rate_date varchar, currency varchar, rate_to_brl varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);
create table if not exists customers (
    customer_id varchar, email varchar, phone varchar, state varchar, created_at varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);

-- 5. COPY INTO, batch 1. The SELECT picks columns by position and adds the file name; _loaded_at is
--    left out of the column list, so it gets its default. PATTERN is a regular expression on the path:
--    ad_spend's pattern also matches the re-sent google file (lesson D01). FILES names exact files.
copy into ad_spend (report_date, platform, campaign_id, currency, spend, impressions, clicks, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, metadata$filename from @landing/batch_1/)
pattern = '.*ad_spend.*[.]csv[.]gz';

copy into campaigns (campaign_id, platform, campaign_name, channel, objective, daily_budget, owner, updated_at, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, $8, metadata$filename from @landing/batch_1/)
files = ('campaigns.csv.gz');

copy into orders (order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, $8, metadata$filename from @landing/batch_1/)
files = ('orders.csv.gz');

copy into fx_rates (rate_date, currency, rate_to_brl, _file_name)
from (select $1, $2, $3, metadata$filename from @landing/batch_1/)
files = ('fx_rates.csv.gz');

copy into customers (customer_id, email, phone, state, created_at, _file_name)
from (select $1, $2, $3, $4, $5, metadata$filename from @landing/batch_1/)
files = ('customers.csv.gz');

-- Expected: ad_spend 1,197 (2 files) · campaigns 12 · orders 7,987 · fx_rates 86 · customers 1,800
select 'ad_spend' as table_name, count(*) as row_count from ad_spend
union all select 'campaigns', count(*) from campaigns
union all select 'orders', count(*) from orders
union all select 'fx_rates', count(*) from fx_rates
union all select 'customers', count(*) from customers;

-- 6. Run the ad_spend COPY again. Expected: "Copy executed with 0 files processed".
--    Each table keeps load metadata for 64 days and skips files it has already loaded.
--    (FORCE = TRUE would load them again: duplicates. The staging dedup of lesson D01 would still hold.)
copy into ad_spend (report_date, platform, campaign_id, currency, spend, impressions, clicks, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, metadata$filename from @landing/batch_1/)
pattern = '.*ad_spend.*[.]csv[.]gz';

-- 7. What was loaded, when, and from which file.
select file_name, status, row_count, row_parsed, first_error_message, last_load_time
from table(information_schema.copy_history(table_name => 'AD_SPEND', start_time => dateadd(hour, -6, current_timestamp())))
order by last_load_time;

-- 8. A dry run. VALIDATION_MODE doesn't work with a transforming SELECT, so load the file as it is
--    into a typed scratch table: RETURN_ERRORS lists the bad rows and loads nothing.
create or replace temporary table fx_rates_typed (rate_date date, currency varchar, rate_to_brl number(10, 4));
copy into fx_rates_typed from @landing/batch_1/fx_rates.csv.gz validation_mode = return_errors;
-- no rows: the file is clean

create or replace temporary table ad_spend_wrong_types (
    report_date date, platform number, campaign_id varchar, currency varchar,
    spend number(12, 2), impressions number, clicks number
);
copy into ad_spend_wrong_types from @landing/batch_1/ad_spend.csv.gz validation_mode = return_errors;
-- one error per row: 'google_ads' is not a number. In raw, every column is text so the load never
-- fails on a type; the casts in dbt staging do, where tests can see it.

-- 9. Batch 2, the second morning (after `make sf-put BATCH=2`). Same COPYs, other folder.
--    Not here: orders_cdc_dms.csv (S04) and meta_insights.ndjson (S03).
copy into ad_spend (report_date, platform, campaign_id, currency, spend, impressions, clicks, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, metadata$filename from @landing/batch_2/)
pattern = '.*ad_spend.*[.]csv[.]gz';

copy into campaigns (campaign_id, platform, campaign_name, channel, objective, daily_budget, owner, updated_at, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, $8, metadata$filename from @landing/batch_2/)
files = ('campaigns.csv.gz');

copy into orders (order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, $8, metadata$filename from @landing/batch_2/)
files = ('orders.csv.gz');

copy into fx_rates (rate_date, currency, rate_to_brl, _file_name)
from (select $1, $2, $3, metadata$filename from @landing/batch_2/)
files = ('fx_rates.csv.gz');
-- Expected for batch 2: ad_spend 29 · campaigns 12 · orders 272 · fx_rates 0 (a header-only file)
