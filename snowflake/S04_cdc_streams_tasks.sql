-- S04 · CDC into a current-state table with a stream, MERGE and a task. Lesson: lessons/S04_cdc_streams_tasks.md
-- batch_2/orders_cdc_dms.csv looks like AWS DMS output: Op (I/U/D), commit time, then the row.
-- Needs S02 done (raw.orders has batch 1) and batch 2 on the stage. Lab incident 20 is this MERGE.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

use role gym_developer;
use warehouse gym_wh;
use schema gym.raw;

-- 1. The landing table for change rows (insert-only), and the table that holds each order's current state.
create table if not exists orders_cdc (
    op varchar, commit_ts varchar,
    order_id varchar, customer_id varchar, ordered_at varchar, status varchar, revenue_brl varchar,
    utm_source varchar, utm_campaign varchar, updated_at varchar,
    _file_name varchar, _loaded_at timestamp_ltz default current_timestamp()
);

create or replace table orders_current (
    order_id     varchar not null,
    customer_id  varchar,
    ordered_at   timestamp_ntz,
    status       varchar,
    revenue_brl  number(12, 2),
    utm_source   varchar,
    utm_campaign varchar,
    updated_at   timestamp_ntz,
    _commit_ts   timestamp_ntz,
    constraint pk_orders_current primary key (order_id)   -- documentation only: Snowflake doesn't enforce it
);

-- Start from the full load (DMS's "full load" phase): batch 1 of raw.orders. Expected: 7,987 rows.
insert into orders_current
select order_id, customer_id, ordered_at::timestamp_ntz, status, revenue_brl::number(12, 2),
       utm_source, utm_campaign, updated_at::timestamp_ntz, updated_at::timestamp_ntz
from orders
where _file_name like 'batch_1/%';

-- 2. A stream records the rows inserted into orders_cdc from now on (append-only: no updates there).
create or replace stream orders_cdc_stream on table orders_cdc append_only = true;

-- 3. Load the change file. The stream now holds 275 rows.
copy into orders_cdc (op, commit_ts, order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _file_name)
from (select $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, metadata$filename from @landing/batch_2/)
files = ('orders_cdc_dms.csv.gz');

select op, count(*) as change_rows, count(distinct order_id) as orders
from orders_cdc_stream
group by 1
order by 1;
-- D 2 2 · I 265 265 · U 8 7: one order changed twice in the same batch (O006864).

-- 4. The BROKEN merge (lab 20): no dedup. O006864's two U rows match the same target row.
--    Expected: error 100090 "Duplicate row detected during DML action". The statement rolls back,
--    so the stream still holds its 275 rows.
merge into orders_current as t
using orders_cdc_stream as s
    on t.order_id = s.order_id
when matched and s.op = 'D' then delete
when matched then update set
    status = s.status,
    revenue_brl = s.revenue_brl::number(12, 2),
    updated_at = s.updated_at::timestamp_ntz,
    _commit_ts = s.commit_ts::timestamp_ntz
when not matched and s.op <> 'D' then insert
    (order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _commit_ts)
    values (s.order_id, s.customer_id, s.ordered_at::timestamp_ntz, s.status, s.revenue_brl::number(12, 2),
            s.utm_source, s.utm_campaign, s.updated_at::timestamp_ntz, s.commit_ts::timestamp_ntz);

select count(*) from orders_cdc_stream;   -- still 275

-- 5. The FIXED merge: keep each order's last change (latest commit time), then apply it.
--    Expected: 265 inserted, 7 updated, 2 deleted. orders_current: 8,250.
merge into orders_current as t
using (
    select *
    from orders_cdc_stream
    qualify row_number() over (partition by order_id order by commit_ts desc) = 1
) as s
    on t.order_id = s.order_id
when matched and s.op = 'D' then delete
when matched then update set
    customer_id = s.customer_id,
    ordered_at = s.ordered_at::timestamp_ntz,
    status = s.status,
    revenue_brl = s.revenue_brl::number(12, 2),
    utm_source = s.utm_source,
    utm_campaign = s.utm_campaign,
    updated_at = s.updated_at::timestamp_ntz,
    _commit_ts = s.commit_ts::timestamp_ntz
when not matched and s.op <> 'D' then insert
    (order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _commit_ts)
    values (s.order_id, s.customer_id, s.ordered_at::timestamp_ntz, s.status, s.revenue_brl::number(12, 2),
            s.utm_source, s.utm_campaign, s.updated_at::timestamp_ntz, s.commit_ts::timestamp_ntz);

select count(*) from orders_cdc_stream;            -- 0: a committed DML that reads a stream moves its offset
select count(*) as orders from orders_current;     -- 8,250
select order_id, status, updated_at, _commit_ts
from orders_current
where order_id in ('O006864', 'O006188', 'QA0001')
order by 1;
-- O006188 refunded · O006864 paid (15:40 beat 10:05) · QA0001 gone (deleted at the source)

-- 6. Automate it: a task runs the fixed merge every 5 minutes, and only when the stream has data
--    (a skipped run doesn't start the warehouse).
create or replace task merge_orders_cdc
    warehouse = gym_wh
    schedule = '5 minute'
    when system$stream_has_data('ORDERS_CDC_STREAM')
as
merge into orders_current as t
using (
    select *
    from orders_cdc_stream
    qualify row_number() over (partition by order_id order by commit_ts desc) = 1
) as s
    on t.order_id = s.order_id
when matched and s.op = 'D' then delete
when matched then update set
    customer_id = s.customer_id,
    ordered_at = s.ordered_at::timestamp_ntz,
    status = s.status,
    revenue_brl = s.revenue_brl::number(12, 2),
    utm_source = s.utm_source,
    utm_campaign = s.utm_campaign,
    updated_at = s.updated_at::timestamp_ntz,
    _commit_ts = s.commit_ts::timestamp_ntz
when not matched and s.op <> 'D' then insert
    (order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _commit_ts)
    values (s.order_id, s.customer_id, s.ordered_at::timestamp_ntz, s.status, s.revenue_brl::number(12, 2),
            s.utm_source, s.utm_campaign, s.updated_at::timestamp_ntz, s.commit_ts::timestamp_ntz);

alter task merge_orders_cdc resume;   -- tasks are created suspended

-- A new change arrives (a refund of order O000002), then run the task now instead of waiting.
insert into orders_cdc (op, commit_ts, order_id, customer_id, ordered_at, status, revenue_brl, utm_source, utm_campaign, updated_at, _file_name)
values ('U', '2026-11-30 10:00:00', 'O000002', 'C00004', '2026-08-01 12:21:32', 'refunded', '87.05', 'google', 'G03',
        '2026-11-30 10:00:00', 'manual test');
execute task merge_orders_cdc;

select name, state, scheduled_time, completed_time, error_message
from table(information_schema.task_history(task_name => 'MERGE_ORDERS_CDC'))
order by scheduled_time desc
limit 5;
select order_id, status, _commit_ts from orders_current where order_id = 'O000002';   -- refunded

-- 7. Suspend the task when you stop: a resumed task keeps its schedule.
alter task merge_orders_cdc suspend;
show tasks like 'MERGE_ORDERS_CDC';   -- state: suspended
