-- S05 · Time Travel, UNDROP and zero-copy clones. Lesson: lessons/S05_time_travel.md
-- Needs S04's orders_current (8,250 rows). Lab incident 24 is the same story.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;
use schema gym.raw;

-- 0. How far back can this table go? Default 1 day; Enterprise allows up to 90.
show parameters like 'DATA_RETENTION_TIME_IN_DAYS' in table orders_current;
alter table orders_current set data_retention_time_in_days = 7;

-- 1. The accident: someone cleans "test data" in the wrong table.
select count(*) from orders_current;                        -- 8,250
delete from orders_current where utm_source = 'tiktok';     -- 579 rows
set delete_qid = last_query_id();                           -- keep the statement's id
select count(*) from orders_current;                        -- 7,671

-- 2. The table as it was just before that statement, and as it was 5 minutes ago.
select count(*) from orders_current before (statement => $delete_qid);   -- 8,250
select count(*) from orders_current at (offset => -60 * 5);              -- needs the table to be 5+ minutes old

-- 3. Repair in place: put back only the deleted rows.
insert into orders_current
select *
from orders_current before (statement => $delete_qid)
where utm_source = 'tiktok';
select count(*) from orders_current;                        -- 8,250 again

-- 4. Or restore the whole table: clone it as it was, check the clone, then swap names.
create or replace table orders_current_restored clone orders_current before (statement => $delete_qid);
select count(*) from orders_current_restored;               -- 8,250
-- alter table orders_current swap with orders_current_restored;   -- when you need it: an instant rename

-- 5. DROP and UNDROP.
drop table orders_current_restored;
show tables history like 'ORDERS_CURRENT_RESTORED';         -- dropped_on is filled in
undrop table orders_current_restored;
select count(*) from orders_current_restored;
drop table orders_current_restored;

-- 6. Zero-copy clone of a whole database: a copy of "prod" in seconds. It costs no storage until
--    one side changes. Typical use: test a risky migration or a dbt full refresh on the clone.
create or replace database gym_clone clone gym;
select count(*) from gym_clone.raw.orders_current;          -- 8,250
delete from gym_clone.raw.orders_current where status = 'cancelled';
select (select count(*) from gym_clone.raw.orders_current) as clone_rows,
       (select count(*) from gym.raw.orders_current) as original_rows;   -- the original didn't change
drop database gym_clone;

-- 7. After S08: dbt-snowflake creates TRANSIENT tables by default (column "kind" below).
--    Transient = at most 1 day of Time Travel and no Fail-safe: cheaper, and fine for tables dbt can
--    rebuild. Not fine for snapshots (lesson D04), which hold history that exists nowhere else.
-- show tables in schema gym.dev_marts;
-- show tables in schema gym.dev_snapshots;
