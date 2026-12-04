# D04 · Snapshots (SCD Type 2) and point-in-time joins (≈ 45 min)

**Answers:** "SCD tipo 2 no dbt?" · (dimensions) · lab incident 17 (SCD2 overlaps and gaps) ·
the history model of your Jobs Index.
**Run first:** `make check-D04` (≈ 30 s). It runs two "mornings": day 1, then batch 2 and a new snapshot.

## 1. Understand (10 min)

**SCD Type 1** overwrites: the campaign table shows today's channel only. **SCD Type 2** keeps one row
per version, with `valid_from` and `valid_to`. You need Type 2 when a report must show the past as it
was: T02 moved from paid_social to paid_video on 29 Nov; its September spend must stay paid_social.

**`dbt snapshot`** (`snapshots/snap_campaigns.yml`) compares the source's current state with the last
version it stored:
- `strategy: timestamp` + `updated_at`: a newer `updated_at` closes the old version and opens a new one.
  Use it when the source has a reliable last-modified column.
- `strategy: check` + `check_cols`: compares the listed columns. Use it when there is no reliable
  `updated_at`. Costs a comparison per row per run.
- `dbt_valid_to_current: "cast('9999-12-31' as timestamp)"`: the open version ends in 9999 instead of
  NULL, so every point-in-time join is a plain `between`-style condition.
- `hard_deletes: invalidate`: when a key disappears from the source, its version is closed.

**Three things people get wrong:**
1. **A snapshot only knows what it has seen.** Its first version of G03 starts at G03's `updated_at`
   (1 Oct), but G03 has spend since August. `dim_campaign.sql` stretches each first version back to
   1900-01-01: an assumption ("before we looked, it was the first state we saw"). Say it out loud in a
   review.
2. **You can't rebuild a snapshot.** A model can be dropped and rebuilt from raw; a snapshot holds
   history that exists nowhere else. Never `--full-refresh` it; back it up (Snowflake: Time Travel and
   clones, S05).
3. **Snapshots see states, not events.** A change made and reverted between two runs is invisible. If
   every change matters, read the change log (CDC, S04) instead.

**Point-in-time join** (`fct_ad_spend_daily.sql`): the version valid on day D is the one with
`valid_from <= D < valid_to`. Note the `cast(... as date)`: a change during a day applies to the **whole
day**. Spend is daily, so that's the only option for spend, and orders use the same rule
(`mart_mmm_weekly.sql`), so channel totals of spend and sales line up.

## 2. Practise (10 min)

`make check-D04` shows the snapshot before and after the second morning:

| When | T02 | M05 |
|---|---|---|
| after day 1 | 1 version, paid_social, open (9999-12-31) | 1 version, budget 160, open |
| after batch 2 + `dbt snapshot` | paid_social until **2026-11-29 13:10**, then paid_video | budget 160 until **2026-11-28 18:40**, then 220 |

Then `dbt build` and T02's spend: 26, 27 and 28 Nov paid_social; **29 Nov paid_video (R$ 641.52)**.
September didn't change. That's SCD2 doing its job.

Run `dbt snapshot` again without new data: nothing changes. A snapshot is idempotent; that's what makes
it safe to schedule.

## 3. Solve (20 min)

**E1. Point in time at a timestamp.** What was M05's daily budget at noon on 28 Nov, and at 20:00?
Write it against `dev_marts.dim_campaign`.

<details><summary>Answer</summary>

```bash
python scripts/q.py "select timestamp '2026-11-28 12:00' as at_time, daily_budget from dev_marts.dim_campaign
  where campaign_id = 'M05' and timestamp '2026-11-28 12:00' >= valid_from and timestamp '2026-11-28 12:00' < valid_to"
```
160 at noon, 220 at 20:00 (change the timestamp). `>=` on the start and `<` on the end: each instant
belongs to exactly one version.
</details>

**E2. The change day.** T02 has 8 orders on 27–29 Nov: 4 counted as paid_social, 4 as paid_video.
Order O008172 was placed at 09:26 São Paulo time (12:26 UTC) on 29 Nov, before the 13:10 change. Which
channel does it get, why, and is that right?

<details><summary>Answer</summary>

paid_video: the join works at day grain, so the version that starts on 29 Nov covers the whole day.
It's a choice, not a bug: spend arrives as a daily total and can't be split by hour, so orders follow
the same rule and the MMM table compares like with like. A per-order report (no spend) could join on
the timestamp instead. Whatever you pick, write it in the model's comment.
(Also check what time zone `updated_at` is in before comparing it with UTC order times.)
</details>

**E3. A deleted campaign.** Suppose G03 is missing from `batch_2/campaigns.csv` (the campaign was
deleted in Google Ads). The snapshot has `hard_deletes: invalidate`. Does G03's version get closed?

<details><summary>Answer</summary>

No. `stg_campaigns` keeps the latest row per campaign **across all loads**, so G03's batch-1 row is still
there and the snapshot never sees it disappear. To detect deletes, staging must read only the **latest
full extract**:
```sql
from {{ source('raw', 'campaigns') }}
where _loaded_at = (select max(_loaded_at) from {{ source('raw', 'campaigns') }})
```
Then the snapshot closes G03's version at the time of the run. And `assert_dim_campaign_ranges`
would fail for G03 ("not exactly one current version"): the rule becomes "at most one". Optional
hands-on: delete G03's line from `data/batch_2/campaigns.csv`, change staging, `make check-D04`, read
the snapshot; then `make data` restores the files.
</details>

**E4. The `check` strategy.** Write the snapshot config for a campaign source without a reliable
`updated_at`, tracking channel, budget, objective, owner and name.

<details><summary>Answer</summary>

```yaml
    config:
      schema: snapshots
      unique_key: campaign_id
      strategy: check
      check_cols: [channel, daily_budget, objective, owner, campaign_name]
      dbt_valid_to_current: "cast('9999-12-31' as timestamp)"
```
`dbt_valid_from` becomes the snapshot's run time, not a business time: you learn *when you noticed*,
not when it changed. With the timestamp strategy you get the source's own change time.
</details>

## 4. Rewrite blind (5 min)

Rewrite `snapshots/snap_campaigns.yml` and the `versions` CTE plus the `valid_from` line of
`dim_campaign.sql` from memory. Then `make check-D04` and `dbt test -s assert_dim_campaign_ranges`.

## 5. Say it in 60 s (PT)

> "No dbt, SCD tipo 2 é o snapshot: ele compara o estado atual da fonte com a última versão guardada.
> Uso a estratégia timestamp quando a fonte tem um updated_at confiável, e check quando não tem. A
> versão aberta termina em 9999-12-31, então o join no tempo é valid_from <= data < valid_to. Três
> cuidados: o snapshot só conhece o que viu, então a primeira versão precisa de uma regra explícita;
> snapshot não se reconstrói, então nunca faço full-refresh e tenho backup; e ele vê estados, não
> eventos. No meu projeto Jobs Index a fonte é um log de eventos, então a SCD2 é um modelo incremental
> construído dos eventos, com testes de uma versão atual por vaga e versões contíguas."

## Where this is in your own work

- **Jobs Index** `remote-jobs-base-main/dbt/models/silver/silver_job_history_scd2.sql`: SCD2 built from
  **events** (one version per run that changed a job), incremental, `MERGE` on Databricks and
  delete+insert on DuckDB. It's not a dbt snapshot because the pipeline has the change log. That
  contrast is a strong interview answer: snapshot when you only get states, build from events when you
  have them.
- Its tests are E3's invariants: `scd2_one_current_version_per_job`, `scd2_versions_are_contiguous`.
- **Lab 17** (`de-incident-lab/incidents/17-model-scd2-overlap-gaps`): what happens without those tests.

Log it: one row in `LOG.md`.
