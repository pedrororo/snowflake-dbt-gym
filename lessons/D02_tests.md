# D02 · Tests: generic, singular, unit, warn vs error, stored failures (≈ 45 min)

**Answers:** "Que testes você escreve? Genérico, singular, unit test: qual a diferença?" ·
"Um stakeholder discordou do número" · how your Jobs Index tests work.
**Run first:** `make check-D02` (≈ 25 s).

## 1. Understand (10 min)

Four kinds of check, from cheapest to most specific:

| Kind | Where | What it answers | In the gym |
|---|---|---|---|
| Generic test | YAML, on a model or column | Is the *shape* right? unique, not null, allowed values, foreign key | `unique`, `not_null`, `accepted_values`, `relationships`, `dbt_utils.unique_combination_of_columns`, `dbt_utils.expression_is_true` |
| Singular test | `tests/*.sql`, a query that returns the bad rows | Does a *business rule* hold? | `assert_mmm_spend_reconciles`, `assert_dim_campaign_ranges`, `assert_fct_orders_matches_staging` |
| Unit test (dbt 1.8+) | YAML `unit_tests:` with fixed input rows and expected output | Is the *logic* right, before it touches real data? | `late_evening_order_belongs_to_the_previous_day`, `weekend_and_holiday_use_the_last_published_rate` |
| Source freshness | `_sources.yml` | Did the data arrive? | lesson D01 |

**Severity.** A test is an error by default. `config: {severity: warn}` makes it a warning, and
`warn_if` / `error_if` set thresholds: `utm_source` warns from 1 unknown value and stops the run from 11.
**`dbt build` runs each model and then its tests**: if a test *errors*, everything downstream of that
model is skipped. That's the point: a bad table doesn't reach a dashboard. A *warning* lets the run go on.

**Count carefully.** `accepted_values` counts **distinct bad values**, not rows. The two QA test orders
(`utm_source = 'qa'`) give `WARN 1`: one bad value, two rows.

**Stored failures.** `store_failures: true` saves the failing rows in a table (`dev_dbt_test__audit.<test>`),
so the person who investigates can query them instead of rerunning the test.

## 2. Practise (10 min)

`make check-D02` runs three groups of tests and then reads the stored failures:

| Command | You should see |
|---|---|
| `dbt test -s test_type:unit` | 2 PASS |
| `dbt test -s test_type:singular` | 3 PASS, `WARN 19 warn_orders_on_days_without_spend` |
| `dbt test -s stg_orders` | `WARN 1 accepted_values_stg_orders_utm_source...` (the `qa` value) |
| stored failures | the first rows: T01 and T02 orders on 2026-09-10 and 09-11 |

**What the 19 are.** Orders attributed to a campaign on a day its platform reported no spend:
13 on 10–12 Sep (TikTok's report never came: an outage) and 6 on 28 Nov (the extraction ran at 09:00,
before the platforms had reported 28 Nov). After `make day2`, 28 Nov's reports arrive and the warning
drops to 13. That's why it is a warning: something to look at, not a reason to stop the run.

Open a unit test (`models/staging/_staging.yml`, at the bottom) and read it as a sentence: *given*
these rows, *expect* these rows. It tests the time-zone logic with three rows and no database data.

## 3. Solve (20 min)

**E1. Write a unit test** for `int_ad_spend_brl`: a USD row converts with the day's rate, a BRL row
stays as it is. Put it in `models/intermediate/_intermediate.yml` and run
`dbt test -s test_type:unit,int_ad_spend_brl` (the comma means AND).

<details><summary>Answer</summary>

```yaml
  - name: usd_spend_converts_with_the_day_rate
    model: int_ad_spend_brl
    given:
      - input: ref('stg_ad_spend')
        rows:
          - {report_date: 2026-09-05, platform: meta_ads, campaign_id: M01, currency: USD, spend: 100.00}
          - {report_date: 2026-09-05, platform: google_ads, campaign_id: G01, currency: BRL, spend: 100.00}
      - input: ref('int_fx_daily')
        rows:
          - {rate_day: 2026-09-05, currency: USD, rate_to_brl: 5.3741}
    expect:
      rows:
        - {campaign_id: M01, spend_brl: 537.41}
        - {campaign_id: G01, spend_brl: 100.00}
```
Add it under the existing `unit_tests:` key. Expected: `1 of 1 PASS`. Columns you leave out of
`given` are NULL; columns you leave out of `expect` aren't compared. Now change 537.41 to 537.40 and
watch it fail with a diff: that's the output you'd paste into a pull request.
</details>

**E2. Make the warning stop the run.** In `_staging.yml`, set the `utm_source` test's `error_if` to
`">0"`. Before running `dbt build`, predict: how many errors, and which models get skipped?

<details><summary>Answer</summary>

`ERROR=1 SKIP=13`: `fct_orders` and `mart_mmm_weekly` (everything downstream of `stg_orders`) plus their
11 tests. `PASS=42`. The spend side still builds: it doesn't depend on `stg_orders`.
Note: with `error_if: ">1"` it would still only warn, because there is **1** distinct bad value.
Put `">10"` back when you're done.
</details>

**E3. A foreign key that passes for the wrong reason.** Add a `relationships` test from
`fct_orders.campaign_id` to `stg_campaigns.campaign_id`. It passes. But 3,400 orders (organic, email,
direct) have no campaign: why doesn't it fail, and what would you add if every order *should* have one?

<details><summary>Answer</summary>

```yaml
      - name: campaign_id
        data_tests:
          - relationships:
              arguments:
                to: ref('stg_campaigns')
                field: campaign_id
```
`relationships` ignores NULLs: it checks "if there is a value, it exists in the parent". A missing value
is a `not_null` question. Here NULL is right (organic orders have no campaign), so no `not_null`. If
every order should have one, add `not_null`, or a singular test that allows NULL only for organic,
email and direct.
</details>

**E4. The stakeholder question.** Marketing says "paid_social spend for the week of 7 Sep
is wrong, it dropped". Using only what's in the gym, how do you answer? Two or three sentences.

<details><summary>Answer</summary>

`assert_mmm_spend_reconciles` passes, so the weekly table holds exactly the daily spend: no loss in the
model. The stored failures of `warn_orders_on_days_without_spend` show TikTok orders on 10–12 Sep with
no spend reported, and `mart_mmm_weekly` marks that week `days_missing = 3`. So the drop is a missing
report from TikTok, not a modelling error: ask for the report to be re-sent, and until then the week
is flagged, not zero (lesson D03).
</details>

## 4. Rewrite blind (5 min)

Rewrite the unit test `late_evening_order_belongs_to_the_previous_day` from memory: three input rows,
two expected rows. Run `dbt test -s test_type:unit`. The hard part is choosing the rows: one late-evening
order, the same order loaded twice, one normal order.

## 5. Say it in 60 s (PT)

> "Uso três tipos. Teste genérico no YAML para a forma: unique, not_null, accepted_values,
> relationships. Teste singular, um SQL que devolve as linhas erradas, para regra de negócio: por
> exemplo, a tabela semanal precisa somar exatamente o gasto diário, ou cada versão de uma SCD2 começa
> onde a anterior termina. E unit test, desde o dbt 1.8, para a lógica com dados fixos: fuso horário,
> câmbio de fim de semana. Defino a severidade: erro para o que não pode chegar ao painel, porque o
> dbt build pula tudo que vem depois; aviso, com limite, para o que alguém precisa olhar. E guardo as
> falhas numa tabela para investigar sem rodar de novo. Quando um cliente discorda de um número, eu
> mostro o teste de reconciliação e as falhas guardadas."

## Where this is in your own work

- **Jobs Index singular tests** (`remote-jobs-base-main/dbt/tests/`): `scd2_one_current_version_per_job`,
  `scd2_versions_are_contiguous`, `scd2_covers_every_run` (catches a backfill the incremental model
  missed), `time_to_close_is_consistent`.
- **Jobs Index unit tests** (`models/gold/_gold_unit_tests.yml`): `kaplan_meier_counts_jobs_that_are_still_open`,
  `role_family_only_covers_jobs_seen_after_attribute_capture`.
- **Outside dbt:** the pipeline's quality gates compare each run's volume per source with the previous
  run and block the publish. Say this too: dbt tests check a table; the gates check a run.

Log it: one row in `LOG.md`.
