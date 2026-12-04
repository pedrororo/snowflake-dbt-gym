# S01 · Your Snowflake trial: account, guardrails, roles, key-pair sign-in (≈ 45 min)

**Answers:** "Walk me through your Snowflake experience" (the start of a true answer) ·
"Já usou Snowflake? Como funciona?" · lab incident 22 (cost guardrails).
**Worksheet:** `snowflake/S01_setup.sql`. **Start the trial only when you can use it for a week or
more:** it runs 30 days from sign-up.

## 1. Understand (10 min)

- **Account → warehouse → database → schema → table.** Storage and compute are separate: data sits
  in the account's storage; a **virtual warehouse** is compute you start, size and pay per second
  (60-second minimum each time it starts). XS = 1 credit an hour; each size up doubles it.
- **Guardrails first** (lab 22's lesson): a resource monitor caps credits; `AUTO_SUSPEND = 60` stops an
  idle warehouse; `STATEMENT_TIMEOUT_IN_SECONDS` kills runaway queries.
- **RBAC:** privileges go to **roles**, roles go to users and to other roles (a hierarchy). The role
  that creates an object **owns** it. ACCOUNTADMIN is for account setup; daily work runs as a role
  like `GYM_DEVELOPER`, which owns the GYM database.
- **Key-pair sign-in:** people sign in with password + MFA; scripts and dbt can't answer an MFA prompt,
  so they use a private key on your laptop and the public key on your Snowflake user.

## 2. Do it (30 min)

1. **Sign up** (you do this, not Claude): Snowflake free trial, **Enterprise edition** (S07's masking
   and row access policies need it; Standard caps Time Travel at 1 day), cloud AWS, the region closest
   to you (São Paulo if offered). Set up MFA when Snowsight asks. Note the sign-up date in `LOG.md`:
   the trial ends 30 days later.
2. In Snowsight, open a new SQL worksheet, paste `snowflake/S01_setup.sql`, replace `YOUR_USER` (3
   places) with the result of `select current_user();`, and run sections 1–4.
3. Make the key pair (the terminal commands are in section 5 of the worksheet), paste the public key
   body into the `alter user` line, run it. `describe user` shows `RSA_PUBLIC_KEY_FP`.
4. Run section 6 for your account identifier. On your laptop, create
   `~/Documents/personal_data/studies/snowflake_dbt_gym/.env.snowflake` (git ignores it):
   ```bash
   export SNOWFLAKE_ACCOUNT=<orgname-accountname from section 6>
   export SNOWFLAKE_USER=<your login name>
   ```
5. Test the connection:
   ```bash
   source .env.snowflake && make sf-debug
   ```
   Expected at the end: `All checks passed!`. If it fails, the message names the part (account, user,
   key, role, warehouse): fix that one.

## 3. Solve (5 min)

**E1.** Draw the role hierarchy after S01 and S07: who inherits from whom?
**E2.** Lab 22: a Large warehouse (8 credits an hour) with `AUTO_SUSPEND = NULL` ran a 5 h 10 min query
from 14:02 and then sat idle until midnight. How many credits, and which two settings stop it?

<details><summary>Answers</summary>

E1. `ACCOUNTADMIN` → `SYSADMIN` → `GYM_DEVELOPER` → `GYM_ANALYST` (S07). Each role above has everything
granted to the roles below it. Your user has `GYM_DEVELOPER` (and through it, `GYM_ANALYST`).

E2. 14:02 → 24:00 ≈ 10 h × 8 = **about 80 credits** for one warehouse. `STATEMENT_TIMEOUT_IN_SECONDS`
would have killed the query; `AUTO_SUSPEND = 60` would have stopped the billing a minute after it ended.
A resource monitor is the last line: it suspends the warehouse at a quota.
</details>

## 4. Say it in 60 s (PT), honest version

> "Snowflake em produção eu não usei; meu dia a dia foi Databricks. Mas montei uma conta de teste com
> as práticas de produção: monitor de créditos antes de tudo, warehouse XS com auto-suspend de 60
> segundos e timeout de query, um papel próprio dono do banco em vez de ACCOUNTADMIN, e autenticação
> por chave para o dbt. Em cima disso rodei carga com COPY INTO, CDC com stream e MERGE, Time Travel e
> mascaramento, e o mesmo projeto dbt que roda localmente em DuckDB."

Say the last sentence only once S02–S08 are done. Log it in `LOG.md`, including any statement you had
to fix.
