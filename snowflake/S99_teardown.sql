-- S99 · Remove everything the gym created, when you are done with the trial (or want a clean restart).
-- Dropped objects stay recoverable with UNDROP for their Time Travel period (1–7 days here).

use role gym_developer;
alter task if exists gym.raw.merge_orders_cdc suspend;
drop database if exists gym;

use role accountadmin;
drop warehouse if exists gym_wh;
drop resource monitor if exists gym_monitor;
drop role if exists gym_analyst;
drop role if exists gym_developer;
-- And the key: alter user YOUR_USER unset rsa_public_key;   then delete ~/.snowflake/gym_rsa_key.p8
