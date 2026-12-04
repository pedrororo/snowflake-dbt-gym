# D06 · Selection, YAML selectors, Slim CI with `state:modified+` and `--defer` (≈ 45 min)

**Answers:** "Como você usa selectors?" · "GitHub Actions CI/CD" · drill: (node selection, YAML selectors, state, `--defer`) · a common gap: "No
`selectors.yml` in Jobs Index".
**Run first:** `make check-D06` (≈ 40 s).

## 1. Understand (10 min)

**Selection syntax** (`--select` / `-s`; `--exclude`):

| You write | You get |
|---|---|
| `fct_orders` | that node |
| `+fct_orders` / `fct_orders+` | it and all its parents / all its children |
| `1+mart_mmm_weekly` | it and its *direct* parents only |
| `@int_fx_daily` | its children, plus every parent of those children (what you need to build the children) |
| `tag:trap`, `path:models/marts`, `config.materialized:table`, `test_type:unit` | by property |
| `a b` (space) / `a,b` (comma) | union / intersection |
| `state:modified+` | what changed against a saved manifest, and everything downstream (needs `--state`) |
| `result:error+` | what failed in the previous run, and downstream (needs `--state`; or simply `dbt retry`) |

**YAML selectors** (`selectors.yml`) give a selection a name, so jobs say `--selector mmm` instead of
a long string, and code review sees one definition. `default: true` makes `daily` the selection when a
command gets no `--select`. **An explicit `--select` replaces the default:** `dbt ls -s stg_orders+`
lists the trap model too. Add `--exclude tag:trap`.

**Slim CI.** A pull request changes a few models. Building the whole project in CI is slow and costs
warehouse credits. Instead:
1. Keep the production `manifest.json` (dbt writes it to `target/` on every run).
2. In CI: `dbt build --select state:modified+ --defer --state <prod manifest folder> --target ci`.
3. `state:modified+` = the changed models and everything downstream. `--defer` = when a selected model
   refs an *unselected* one, read it from production instead of building it.

So CI builds 5 tables, not 12, and still tests the changed logic end to end.

## 2. Practise (10 min)

`make check-D06` does two things (`scripts/d06_slim_ci.sh` has the second, commented step by step):

| Step | You should see |
|---|---|
| `dbt ls --selector mmm` vs `lessons/expected/D06_mmm_models.txt` | no diff, then `>>> selector mmm = the 11 expected models` |
| build "prod", save its manifest, add a comment line to `stg_fx_rates.sql` | (the script restores the file at the end) |
| `state:modified+` | `stg_fx_rates`, `int_fx_daily`, `int_ad_spend_brl`, `fct_ad_spend_daily`, `mart_mmm_weekly` |
| tables in `ci_*` schemas | exactly those 5 (plus a stored-failures table); `mart_mmm_weekly` read `dim_campaign` and `fct_orders` from `prod_marts` |

Why does a comment count as "modified"? dbt compares the file's checksum. A whitespace change triggers a
CI build: cheap with Slim CI, which is the point.

## 3. Solve (20 min)

**E1. Predict, then check.** Write down which **models** each selection returns, then run
`dbt ls -s "<selection>" --resource-type model --output name`:
(a) `+fct_ad_spend_daily` (b) `stg_orders+` (c) `1+mart_mmm_weekly` (d) `@int_fx_daily`
(e) `path:models/marts,config.materialized:table`

<details><summary>Answer</summary>

(a) 8: `dim_campaign fct_ad_spend_daily int_ad_spend_brl int_calendar int_fx_daily stg_ad_spend
stg_campaigns stg_fx_rates` (the snapshot is a parent too, but not a model: add `snapshot` to
`--resource-type` to see it).
(b) `d03_fanout_wrong fct_orders mart_mmm_weekly stg_orders`: the trap appears, because an explicit
`--select` replaces the default selector.
(c) `dim_campaign fct_ad_spend_daily fct_orders int_calendar mart_mmm_weekly`.
(d) all 12 models: `mart_mmm_weekly` is a descendant of `int_fx_daily` and needs almost everything, and
`d03_fanout_wrong` needs `fct_orders` and its parents.
(e) `dim_campaign fct_ad_spend_daily mart_mmm_weekly`: `fct_orders` is in marts but incremental.
</details>

**E2. Write a selector.** Add `spend_nightly` to `selectors.yml`: `fct_ad_spend_daily` with all its
parents, without the trap. Check with `dbt ls --selector spend_nightly --resource-type model snapshot
--output name`.

<details><summary>Answer</summary>

```yaml
  - name: spend_nightly
    description: Daily spend in BRL and everything it needs, without the lesson trap.
    definition:
      union:
        - method: fqn
          value: fct_ad_spend_daily
          parents: true
        - exclude:
            - method: tag
              value: trap
```
9 nodes: the 8 models of E1(a) plus `snap_campaigns`. 37 nodes in all when tests are included
(`dbt ls --selector spend_nightly | wc -l`): tests come along with the models they test.
</details>

**E3. The CI workflow.** Sketch the GitHub Actions job that runs Slim CI on every pull request against
Snowflake. Which secrets does it need, and where does the production manifest come from?

<details><summary>Answer</summary>

A sketch (not run here; S08 is where you'd try it on the trial):
```yaml
name: dbt-slim-ci
on: pull_request
jobs:
  slim-ci:
    runs-on: ubuntu-latest
    env:
      SNOWFLAKE_ACCOUNT: ${{ secrets.SNOWFLAKE_ACCOUNT }}
      SNOWFLAKE_USER: ${{ secrets.SNOWFLAKE_CI_USER }}
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"
      - run: pip install -r requirements.txt && dbt deps
      - name: Private key for key-pair sign-in
        run: |
          mkdir -p ~/.snowflake
          printf '%s\n' "${{ secrets.SNOWFLAKE_CI_PRIVATE_KEY }}" > ~/.snowflake/gym_rsa_key.p8
          chmod 600 ~/.snowflake/gym_rsa_key.p8
      - name: Production manifest
        # Saved by the production job after each run: an artifact, an S3 bucket or a release asset.
        run: mkdir -p state/prod && aws s3 cp s3://<bucket>/dbt/prod/manifest.json state/prod/
      - name: Build what changed
        run: dbt build --select state:modified+ --defer --state state/prod --target snowflake_ci
```
Secrets: account, a CI user (a service user, not yours), its private key, and read access to wherever
the manifest lives. `snowflake_ci` is a profile target with its own schema (for example one per pull
request), dropped after the merge. The production job's last step uploads its `target/manifest.json`.
</details>

**E4. Your own project (the gap).** Jobs Index has tags per layer but no `selectors.yml`. Write two
selectors you would add there, in words: their names and definitions.

<details><summary>Answer</summary>

For example: `nightly` (default: everything except anything tagged as an exploration or a heavy
rebuild) and `gold_refresh` (`fqn: gold_time_to_close`, `parents: true`, plus `gold_daily_lifecycle`), so
the daily job and a "refresh the public numbers" job are named, reviewed definitions. If you add them
for real, that's a small pull request you can talk about.
</details>

## 4. Rewrite blind (5 min)

Rewrite `selectors.yml` (both selectors, with `default: true`) and the Slim CI command from memory:
`dbt build --select state:modified+ --defer --state state/prod --target ci`. Run `make check-D06`.

## 5. Say it in 60 s (PT)

> "Uso seleção por grafo e por propriedade: mais na frente pega os pais, mais atrás os filhos, e
> filtro por tag, pasta ou tipo de teste. Para o que roda todo dia, defino selectors em YAML, com um
> padrão, para o job e a revisão de código lerem uma definição só. No CI, uso Slim CI: guardo o
> manifest de produção e, no pull request, rodo state:modified+ com --defer. Ele constrói só o que
> mudou e o que vem depois, e lê o resto de produção. Num treino, mudar um modelo de câmbio construiu
> cinco tabelas em vez de doze. No Jobs Index eu uso tags por camada; selectors em YAML e Slim CI eu
> pratiquei nesse projeto de treino."

## Where this is in your own work

- **Jobs Index:** tags `staging`, `silver`, `gold` in `dbt_project.yml`; graph selection in `docs/DBT.md`
  (for example `dbt build --select +gold_quality_checks`); every change goes through a pull request with
  CI, but CI runs the Python tests, not a Slim CI dbt build. Honest version: "I know the pattern and
  practised it; my project's CI doesn't need it yet."

Log it: one row in `LOG.md`.
