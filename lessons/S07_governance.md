# S07 · Roles, masking and row access policies on personal data (≈ 45 min)

**Answers:** "How do you protect PHI in the pipeline?" · lab
incident 24 (grants and masking) · "How do you give analysts access without exposing PII?"
**Worksheet:** `snowflake/S07_governance.sql`. **Needs:** Enterprise edition, S02 (`raw.customers`).

## 1. Understand (10 min)

- **RBAC:** privileges on objects go to roles; roles go to users and to other roles. Grant the least
  that works: an analyst needs `USAGE` on the warehouse, database and schema, and `SELECT` on tables.
  Not `ALL`.
- **Masking policy:** a function attached to a column. Each query evaluates it for the querying role,
  so the same table shows clear or masked values. Your data isn't copied or changed.
- **Row access policy:** a function attached to a table that returns true/false per row, often with a
  mapping table (role → allowed states).
- **Which role is "the user"?** `CURRENT_ROLE()` is the primary role only. `IS_ROLE_IN_SESSION('X')` is
  true if X is the primary role, inherited by it, or a **secondary role**. New users have
  `DEFAULT_SECONDARY_ROLES = ('ALL')`, so all their roles are active at once: test policies with
  `use secondary roles none`.
- **Audit:** `ACCOUNT_USAGE.ACCESS_HISTORY` (Enterprise) records which columns each query read. For PHI
  under HIPAA: Snowflake signs a BAA on Business Critical edition.

## 2. Do it (20 min)

| Step | Expected |
|---|---|
| create `gym_analyst`, grants | succeed |
| masking policies on email and phone | succeed |
| row access policy with `state_access` (GYM_ANALYST → SP) | succeeds |
| as `gym_analyst`, secondary roles none | emails `*****@example.com`, phones `*** ****-0001`, **701** customers, 1 state |
| as `gym_developer` | clear values, **1,800** customers, 10 states |
| `policy_references` | three rows: two masking policies, one row access policy |

## 3. Solve (15 min)

**E1. The copy trap.** You build `stg_customers` (D01, E3) on Snowflake as a **table** (not a view),
running dbt as `GYM_DEVELOPER`, and grant `SELECT` on it to `gym_analyst`. What does the analyst see?
**E2.** dbt drops and recreates tables on every run. A `grant select on table` you ran by hand last
week: is it still there? Two ways to make grants survive.
**E3.** Lab 24's analyst could `DELETE` because of `GRANT ALL ON TABLE ... TO ROLE ANALYST`. Write the
grant they needed, and the query that finds other `ALL` grants.

<details><summary>Answers</summary>

E1. **Clear emails and phones.** `create table as select` ran as `GYM_DEVELOPER`, who sees clear values,
and wrote them into a new table that has no policy. Masking follows the column it's attached to, not
the data. Fixes: keep PII models as views; or attach the policy in dbt (a `post_hook` with
`alter table {{ this }} modify column email set masking policy gym.raw.pii_email_mask`); or tag-based
masking (a policy on a tag, the tag on every PII column); or don't carry PII into marts at all (hash it).
As a view, the gym's `stg_customers` reads `raw.customers` with the analyst's role: masked.

E2. No: the new table starts with no grants. Use dbt's `grants:` config
(`+grants: {select: ['gym_analyst']}` in `dbt_project.yml`), which re-applies them after each build;
or `grant select on future tables in schema gym.dev_marts to role gym_analyst`.

E3. `grant select on table <table> to role analyst;` (plus `usage` on the database and schema). Find
the others:
```sql
select grantee_name, privilege, granted_on, table_catalog || '.' || table_schema || '.' || name as object_name
from snowflake.account_usage.grants_to_roles
where privilege in ('OWNERSHIP', 'DELETE', 'UPDATE', 'INSERT', 'TRUNCATE')
  and granted_on = 'TABLE'
  and grantee_name not in ('ACCOUNTADMIN', 'SYSADMIN', 'GYM_DEVELOPER')
  and deleted_on is null;
```
</details>

## 4. Say it in 60 s (PT)

> "Dado pessoal eu protejo em camadas. Acesso por papel, com o mínimo: analista tem USAGE e SELECT,
> nunca GRANT ALL. Nas colunas sensíveis, masking policy: o mesmo SELECT mostra o e-mail aberto para
> quem precisa e mascarado para os outros, decidido na hora da consulta. Por linha, row access policy
> com uma tabela de mapeamento, por exemplo analista só vê o estado dele. Cuidado com cópia: um modelo
> materializado como tabela por um papel privilegiado leva o dado aberto e perde a política; então
> aplico a política no dbt ou uso tag. E auditoria pela ACCESS_HISTORY. Para dado de saúde, BAA com o
> fornecedor e dado sintético em desenvolvimento."

Log it in `LOG.md`.
