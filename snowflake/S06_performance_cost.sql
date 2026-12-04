-- S06 · Performance and cost: pruning, the result cache, warehouse size, spilling, the bill.
-- Lesson: lessons/S06_performance_cost.md · Lab incident 22 is the cost story.
-- Uses SNOWFLAKE_SAMPLE_DATA (read-only, shared by Snowflake). If your account doesn't have it:
--     use role accountadmin;
--     create database snowflake_sample_data from share sfc_samples.sample_data;
--     grant imported privileges on database snowflake_sample_data to role gym_developer;
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;

-- Measure the warehouse, not the result cache:
alter session set use_cached_result = false;

-- 1. Size. COUNT(*) on a whole table is answered from metadata.
select count(*) from snowflake_sample_data.tpch_sf10.lineitem;   -- about 60 million rows

-- 2. Pruning. A table is stored in micro-partitions, each with min/max per column. A filter skips the
--    partitions whose range can't match. Run each query, then open its Query Profile (Query History,
--    or the "..." menu over the results) and compare "Partitions scanned" with "Partitions total".
select count(*) as line_items, sum(l_extendedprice) as revenue
from snowflake_sample_data.tpch_sf10.lineitem
where l_shipdate between '1995-01-01' and '1995-01-31';

select operator_type, operator_statistics:pruning as pruning
from table(get_query_operator_stats(last_query_id()))
where operator_type = 'TableScan';

select count(*) as line_items, sum(l_extendedprice) as revenue
from snowflake_sample_data.tpch_sf10.lineitem
where l_comment like '%special requests%';

select operator_type, operator_statistics:pruning as pruning
from table(get_query_operator_stats(last_query_id()))
where operator_type = 'TableScan';
-- A LIKE on free text can't prune: every partition's min/max range could contain a match.

-- 3. The result cache. With it on, the second identical query returns in ~0 s: Query Profile shows
--    QUERY RESULT REUSE, no warehouse time, no credits (valid 24 h if the data didn't change).
alter session set use_cached_result = true;
select l_returnflag, l_linestatus, sum(l_quantity) as qty, avg(l_extendedprice) as avg_price, count(*) as line_items
from snowflake_sample_data.tpch_sf10.lineitem
where l_shipdate <= '1998-09-02'
group by 1, 2
order by 1, 2;
-- run the same query again, then compare the two in Query History
alter session set use_cached_result = false;

-- 4. Warehouse size. XS = 1 credit an hour, S = 2, M = 4...; billed per second with a 60-second minimum
--    each time it starts. Bigger is faster for big scans and sorts; for small queries it only costs more.
alter warehouse gym_wh set warehouse_size = small;
select l_returnflag, l_linestatus, sum(l_quantity) as qty, avg(l_extendedprice) as avg_price, count(*) as line_items
from snowflake_sample_data.tpch_sf10.lineitem
where l_shipdate <= '1998-09-02'
group by 1, 2
order by 1, 2;
alter warehouse gym_wh set warehouse_size = xsmall;   -- back to the smallest, always

-- 5. Spilling: a sort that doesn't fit in memory writes to local disk, then remote storage (slow).
select l_orderkey, l_comment
from snowflake_sample_data.tpch_sf10.lineitem
order by l_comment
limit 10;
-- Query Profile > Statistics: "Bytes spilled to local storage". The fix is a bigger warehouse or less
-- data in the sort (filter first, sort fewer columns), not waiting longer.

-- 6. Where the money went. ACCOUNT_USAGE views lag: up to ~45 min for queries, ~3 h for metering.
select start_time, warehouse_size, round(total_elapsed_time / 1000, 1) as seconds,
       partitions_scanned, partitions_total, bytes_spilled_to_local_storage, left(query_text, 80) as query_start
from snowflake.account_usage.query_history
where warehouse_name = 'GYM_WH'
order by start_time desc
limit 20;

select to_date(start_time) as day, warehouse_name, round(sum(credits_used), 3) as credits
from snowflake.account_usage.warehouse_metering_history
where start_time >= dateadd(day, -7, current_timestamp())
group by 1, 2
order by 1, 2;

-- 7. The guardrails from S01.
show warehouses like 'GYM_WH';
show parameters like 'STATEMENT_TIMEOUT_IN_SECONDS' in warehouse gym_wh;
show resource monitors;
