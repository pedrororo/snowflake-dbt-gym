-- S07 · Roles, masking policies and row access policies on personal data. Lesson: lessons/S07_governance.md
-- Needs Enterprise edition (the trial lets you pick it) and raw.customers from S02.
-- Lab incident 24 (grants) and PHI/HIPAA-style masking are the same topic.
-- Written from the Snowflake docs, syntax-checked offline, not yet run on an account.

-- 1. An analyst role that may read customers. ACCOUNTADMIN owns the warehouse, so it grants that part.
use role accountadmin;
create role if not exists gym_analyst comment = 'snowflake_dbt_gym: reads customers, sees masked personal data';
grant role gym_analyst to role gym_developer;          -- you can switch to it; gym_developer inherits its grants
grant usage on warehouse gym_wh to role gym_analyst;

use role gym_developer;
use warehouse gym_wh;
use schema gym.raw;
grant usage on database gym to role gym_analyst;
grant usage on schema gym.raw to role gym_analyst;
grant select on table gym.raw.customers to role gym_analyst;

-- 2. Masking policies: who sees the clear value is decided when the query runs, per role.
create masking policy if not exists pii_email_mask as (val varchar) returns varchar ->
    case
        when is_role_in_session('GYM_DEVELOPER') then val
        else regexp_replace(val, '^[^@]+', '*****')
    end;

create masking policy if not exists pii_phone_mask as (val varchar) returns varchar ->
    case
        when is_role_in_session('GYM_DEVELOPER') then val
        else '*** ****-' || right(val, 4)
    end;

alter table customers modify column email set masking policy pii_email_mask force;
alter table customers modify column phone set masking policy pii_phone_mask force;

-- 3. A row access policy: an analyst sees only the states mapped to their role.
create table if not exists state_access (role_name varchar, state varchar);
insert into state_access (role_name, state)
select 'GYM_ANALYST', 'SP'
where not exists (select 1 from state_access where role_name = 'GYM_ANALYST' and state = 'SP');

create row access policy if not exists customers_by_state as (state_value varchar) returns boolean ->
    is_role_in_session('GYM_DEVELOPER')
    or exists (
        select 1
        from gym.raw.state_access as a
        where a.role_name = current_role()
          and a.state = state_value
    );

alter table customers drop all row access policies;
alter table customers add row access policy customers_by_state on (state);

-- 4. Look as the analyst. New users get DEFAULT_SECONDARY_ROLES = ('ALL'): all your other roles stay
--    active as secondary roles, IS_ROLE_IN_SESSION('GYM_DEVELOPER') stays true, and nothing looks masked.
--    Turn secondary roles off for this test.
use role gym_analyst;
use secondary roles none;
use warehouse gym_wh;
select customer_id, email, phone, state from gym.raw.customers order by customer_id limit 5;
-- *****@example.com · *** ****-0001 · SP only
select count(*) as customers, count(distinct state) as states from gym.raw.customers;   -- 701 · 1

-- 5. And as yourself.
use role gym_developer;
select count(*) as customers, count(distinct state) as states from gym.raw.customers;   -- 1,800 · 10
select customer_id, email, phone from gym.raw.customers order by customer_id limit 3;   -- clear values

-- 6. Which columns have which policy, and who read what (ACCESS_HISTORY lags up to ~3 h; Enterprise).
select *
from table(information_schema.policy_references(ref_entity_name => 'gym.raw.customers', ref_entity_domain => 'table'));

select query_start_time, user_name, direct_objects_accessed
from snowflake.account_usage.access_history
where query_start_time >= dateadd(day, -1, current_timestamp())
order by query_start_time desc
limit 10;

use secondary roles all;   -- back to the default
