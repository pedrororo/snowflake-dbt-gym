# Snowflake + dbt gym. `make help` lists the targets; README.md has the road, lessons/ the steps.
SHELL := /bin/bash
PY    := .venv/bin/python
DBT   := .venv/bin/dbt
Q     := $(PY) scripts/q.py
SNAP  := select campaign_id, channel, daily_budget, dbt_valid_from, dbt_valid_to from dev_snapshots.snap_campaigns where campaign_id in ('T02', 'M05') order by 1, 4
ORDERS := select count(*) as orders, sum(case when status = 'refunded' then 1 else 0 end) as refunded, max(order_date) as last_order_date from dev_marts.fct_orders

.PHONY: help setup data reset day1 day2 docs checks check-D01 check-D02 check-D03 check-D04 \
        check-D05 check-D06 break-D01 break-D05 sqlcheck sf-debug sf-put sf-build

help: ## list the targets
	@awk -F ':.*## ' '/^[a-zA-Z0-9_-]+:.*## / {printf "  %-11s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

setup: ## create .venv with dbt (DuckDB + Snowflake adapters), then install dbt packages
	python3 -m venv .venv
	.venv/bin/pip install -q --upgrade pip
	.venv/bin/pip install -q -r requirements.txt
	$(DBT) deps

data: ## regenerate data/ (deterministic: the same files every time)
	$(PY) scripts/generate_data.py

reset: ## delete the local database
	rm -f gym.duckdb gym.duckdb.wal

day1: reset ## morning 1: load batch_1 and build everything (the snapshot too)
	$(PY) scripts/load_raw_duckdb.py 1
	$(DBT) build

day2: ## morning 2: load batch_2 on top of day1 and build again (incremental, snapshot)
	$(PY) scripts/load_raw_duckdb.py 2
	$(DBT) build

docs: ## build the docs site (lineage graph) and serve it on http://localhost:8080
	$(DBT) docs generate && $(DBT) docs serve --port 8080

checks: ## run every lesson check, each from a fresh day1
	for c in D01 D02 D03 D04 D05 D06; do $(MAKE) --no-print-directory check-$$c || exit 1; done

check-D01: day1 ## D01 sources, staging, dedup, time zones, freshness
	$(Q) "select count(*) as raw_rows, count(distinct report_date || campaign_id) as distinct_day_campaigns from raw.ad_spend" "select count(*) as staging_rows from dev_staging.stg_ad_spend"
	$(Q) "select order_id, ordered_at_utc, order_date from dev_staging.stg_orders where hour(ordered_at_utc) < 3 order by order_id limit 3"
	-$(DBT) source freshness

break-D01: day1 ## D01 broken on purpose: staging without dedup, so the unique test fails
	-$(DBT) build -s stg_ad_spend --vars '{d01_dedup: false}'
	@echo ">>> The unique test failed: the re-sent google_ads file doubled 2026-10-12. Back to the fixed model:"
	$(DBT) build -s stg_ad_spend

check-D02: day1 ## D02 tests: unit, singular, warn thresholds, stored failures
	$(DBT) test -s test_type:unit
	$(DBT) test -s test_type:singular
	$(DBT) test -s stg_orders
	$(Q) "select * from dev_dbt_test__audit.warn_orders_on_days_without_spend order by order_date, order_id limit 5"

check-D03: day1 ## D03 grain and fan-out, the as-of FX rate, the MMM table, missing vs zero
	$(DBT) run -s d03_fanout_wrong
	$(Q) "select (select round(sum(spend_brl), 2) from dev_marts.fct_ad_spend_daily) as right_spend_brl, (select round(sum(spend_brl), 2) from dev_lessons.d03_fanout_wrong) as fanout_spend_brl"
	$(Q) "select rate_day, rate_to_brl, last_rate_date, is_carried_forward from dev_intermediate.int_fx_daily where rate_day between date '2026-09-04' and date '2026-09-08' order by 1"
	$(Q) "select week_start, channel, spend_brl, orders, days_missing, has_reporting_gap from dev_marts.mart_mmm_weekly where week_start in (date '2026-08-31', date '2026-09-07') order by 1, 2"

check-D04: day1 ## D04 snapshots (SCD2) and point-in-time joins, across two mornings
	$(Q) "$(SNAP)"
	$(PY) scripts/load_raw_duckdb.py 2
	$(DBT) snapshot
	$(Q) "$(SNAP)"
	$(DBT) build
	$(Q) "select report_date, campaign_id, channel, spend_brl from dev_marts.fct_ad_spend_daily where campaign_id = 'T02' and report_date >= date '2026-11-26' order by 1"

check-D05: day1 ## D05 incremental model: late orders, refunds, the watermark, the lookback
	$(Q) "$(ORDERS)"
	$(PY) scripts/load_raw_duckdb.py 2
	$(DBT) build
	$(Q) "$(ORDERS)"
	$(Q) "select order_id, ordered_at_utc, order_date, status, updated_at_utc from dev_marts.fct_orders where order_date < date '2026-11-28' and updated_at_utc > timestamp '2026-11-29' order by order_date, order_id limit 6"

break-D05: day1 ## D05 broken on purpose: watermark on event time, so the equality test fails
	$(PY) scripts/load_raw_duckdb.py 2
	-$(DBT) build --vars '{d05_watermark: event_time}'
	@echo ">>> assert_fct_orders_matches_staging failed: late orders and refunds of older orders were skipped. Rebuilding:"
	$(DBT) build -s fct_orders+ --exclude tag:trap --full-refresh

check-D06: day1 ## D06 selectors, graph operators, state:modified+ with --defer (Slim CI)
	@mkdir -p target
	$(DBT) -q ls --selector mmm --resource-type model --output name | sort > target/d06_mmm_models.txt
	diff -u lessons/expected/D06_mmm_models.txt target/d06_mmm_models.txt && echo ">>> selector mmm = the 11 expected models"
	bash scripts/d06_slim_ci.sh

sqlcheck: ## syntax-check snowflake/*.sql offline with sqlglot
	$(PY) scripts/check_snowflake_sql.py

sf-debug: ## test the Snowflake connection (lesson S08)
	$(DBT) debug --target snowflake

sf-put: ## upload data/batch_N to the stage GYM.RAW.LANDING: make sf-put BATCH=1 (lesson S02)
	$(PY) scripts/sf_put.py $(BATCH)

sf-build: ## dbt build on Snowflake (lesson S08)
	$(DBT) build --target snowflake
