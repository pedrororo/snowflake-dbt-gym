# S02 · Loading: stages, file formats, COPY INTO, and the S3 path (≈ 50 min)

**Answers:** "How would you load S3 data into Snowflake?" · "S3 → Snowflake
ingestion" · what `scripts/load_raw_duckdb.py` does locally (lesson D01).
**Worksheet:** `snowflake/S02_load.sql`. **Needs:** S01 done, then `source .env.snowflake && make sf-put BATCH=1`.

## 1. Understand (10 min)

- **Stage:** where files wait before loading. Internal (inside Snowflake: user `@~`, table `@%t`, or
  named `@landing`) or **external** (your S3 bucket, through a storage integration).
- **File format:** how to read the files (CSV with a header, JSON, Parquet...).
- **`COPY INTO <table>`:** bulk load from a stage, run by a warehouse. It keeps **load metadata** per
  table for 64 days and skips files it already loaded, so a retry is safe (idempotent).
  `FORCE = TRUE` reloads anyway (duplicates). `ON_ERROR` decides what a bad row does
  (`ABORT_STATEMENT` is COPY's default; `CONTINUE`, `SKIP_FILE`).
- **Transforming COPY:** `copy into t (cols) from (select $1, $2, metadata$filename from @stage)` picks
  columns by position and adds metadata, like `_file_name` here. Columns left out of the list get their
  default (`_loaded_at`).
- **Snowpipe:** the same `COPY` as a pipe, run by Snowflake (serverless) when S3 notifies that a file
  arrived. Minutes of latency, no warehouse to manage.

## 2. Do it (25 min)

Run the worksheet section by section. Expected:

| Step | Result |
|---|---|
| `list @landing` | 8 files under `batch_1/`, all `.gz` |
| query the staged `fx_rates` file | 5 rows, before any load |
| COPY batch 1 | ad_spend **1,197** (2 files) · campaigns 12 · orders 7,987 · fx_rates 86 · customers 1,800 |
| COPY ad_spend again | `Copy executed with 0 files processed` |
| `copy_history` | one row per file: `LOADED`, row counts, load time |
| `validation_mode` on the typed table | no errors; on the wrong types: one error per row |
| `make sf-put BATCH=2`, then section 9 | ad_spend 29 · campaigns 12 · orders 272 · fx_rates 0 |

Same counts as DuckDB's `raw` schema: the dbt project will see the same data (S08).

## 3. Solve (15 min)

**E1.** Why is "0 files processed" a feature? When would you use `FORCE = TRUE`?
**E2.** In raw every column is text, so a bad value never fails the load. Where does it fail instead,
and why is that better?
**E3.** Write the S3 → Snowflake path in five steps, with the object names.

<details><summary>Answers</summary>

E1. A scheduler retries the whole job after a failure; files already loaded are skipped, so the retry
doesn't duplicate them. `FORCE` is for a deliberate reload after you deleted the rows (and know why).

E2. In dbt staging (`cast(spend as decimal(12, 2))`): the build fails or a test fails, with the model
and the column named, and raw still holds the file exactly as received for the investigation. A typed
raw table rejects rows at load time, where they're harder to see.

E3. (Not runnable without an AWS account; know the names.)
1. IAM role in AWS that can read the bucket prefix.
2. `create storage integration s3_int type = external_stage storage_provider = 'S3' enabled = true
   storage_aws_role_arn = '<role arn>' storage_allowed_locations = ('s3://<bucket>/landing/');`
   then `desc integration s3_int` gives Snowflake's IAM user ARN and external ID for the role's trust
   policy. No access keys anywhere.
3. `create stage s3_landing url = 's3://<bucket>/landing/' storage_integration = s3_int file_format = (format_name = 'csv_header');`
4. Batch: `copy into raw.orders ... from @s3_landing/orders/` on a schedule (task, Airflow). Continuous:
   `create pipe orders_pipe auto_ingest = true as copy into ...`; `show pipes` gives the SQS ARN to set
   as the bucket's event notification.
5. Then dbt: sources on `raw`, freshness on `_loaded_at`, staging dedup (D01).
</details>

## 4. Say it in 60 s (PT)

> "Do S3 para o Snowflake: uma storage integration com uma role do IAM, sem chave de acesso; um stage
> externo apontando para o prefixo; e COPY INTO para carga em lote, ou Snowpipe com auto-ingest quando
> o arquivo chega e a notificação do S3 dispara. A tabela raw fica com tudo como texto, mais o nome do
> arquivo e a hora da carga. O COPY guarda o histórico dos arquivos carregados, então rodar de novo não
> duplica. Depois, o dbt tipa, deduplica e testa. No meu treino carreguei os mesmos arquivos no
> DuckDB e no Snowflake e conferi as contagens."

Log it in `LOG.md` (and every statement you had to fix).
