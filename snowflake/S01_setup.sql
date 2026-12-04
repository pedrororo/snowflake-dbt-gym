-- S01 · One-time setup of your Snowflake trial for the gym. Lesson: lessons/S01_setup.md
-- Run in a Snowsight worksheet, top to bottom, once. A few minutes, almost no credits.
-- Before running: find and replace YOUR_USER (3 places) with your login name (`select current_user();`).
--
-- Written from the Snowflake docs and syntax-checked offline (`make sqlcheck`), NOT yet run on an
-- account. If a statement fails, fix it here and write the fix in LOG.md: that's part of the lesson.

use role accountadmin;

-- 1. A spending cap before anything else (lab incident 22). 10 credits a month for the gym's warehouse:
--    an email at 50%, suspend at 90% (running queries finish), suspend at 100% (running queries stop).
create or replace resource monitor gym_monitor
    with credit_quota = 10
    frequency = monthly
    start_timestamp = immediately
    triggers
        on 50 percent do notify
        on 90 percent do suspend
        on 100 percent do suspend_immediate;

-- 2. The smallest warehouse. It stops after 60 s without queries and starts again on the next one.
--    A query running over 15 minutes is cancelled: in the gym, that's always a mistake.
create warehouse if not exists gym_wh
    warehouse_size = xsmall
    auto_suspend = 60
    auto_resume = true
    initially_suspended = true
    statement_timeout_in_seconds = 900
    comment = 'snowflake_dbt_gym';
alter warehouse gym_wh set resource_monitor = gym_monitor;

-- 3. A role for the daily work. ACCOUNTADMIN is for account setup only, never for dbt or loads.
create role if not exists gym_developer comment = 'snowflake_dbt_gym: owns the GYM database';
grant role gym_developer to role sysadmin;                   -- the role hierarchy: SYSADMIN inherits it
grant role gym_developer to user YOUR_USER;
grant usage, operate on warehouse gym_wh to role gym_developer;
grant create database on account to role gym_developer;
grant execute task on account to role gym_developer;              -- S04: tasks
grant apply masking policy on account to role gym_developer;      -- S07: masking policies
grant apply row access policy on account to role gym_developer;   -- S07: row access policies
grant imported privileges on database snowflake to role gym_developer;   -- S06: ACCOUNT_USAGE views

-- 4. The database, owned by the role that works in it (so dbt can create its schemas).
use role gym_developer;
use warehouse gym_wh;
create database if not exists gym comment = 'snowflake_dbt_gym';
create schema if not exists gym.raw comment = 'landing tables, written by COPY INTO (S02)';
select current_role(), current_warehouse(), current_database(), current_schema();

-- 5. Key-pair sign-in for dbt and scripts/sf_put.py. Scripts can't answer an MFA prompt, so they sign
--    in with a key. In a terminal on your laptop (not here):
--      mkdir -p ~/.snowflake && cd ~/.snowflake
--      openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out gym_rsa_key.p8 -nocrypt
--      openssl rsa -in gym_rsa_key.p8 -pubout -out gym_rsa_key.pub
--      chmod 600 gym_rsa_key.p8
--    The .p8 file is the private key: it never leaves your laptop and never goes into git.
--    Paste the body of gym_rsa_key.pub below: the lines between BEGIN and END, joined into one line.
use role accountadmin;
alter user YOUR_USER set rsa_public_key = 'PASTE_THE_PUBLIC_KEY_BODY_HERE';
describe user YOUR_USER;   -- the RSA_PUBLIC_KEY_FP row shows a fingerprint when it worked

-- 6. Your account identifier, for the SNOWFLAKE_ACCOUNT environment variable:
select current_organization_name() || '-' || current_account_name() as snowflake_account;

-- 7. Check the guardrails.
show warehouses like 'GYM_WH';             -- auto_suspend 60, auto_resume true, resource_monitor GYM_MONITOR
show resource monitors like 'GYM_MONITOR'; -- credit_quota 10
use role gym_developer;
