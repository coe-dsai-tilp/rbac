# Database roles

Three roles, each with one job. Before this, one role did everything: the API
and the workers connected as `commons_app`, which held
`SELECT, INSERT, UPDATE, DELETE` on every table with nothing in the database
behind it.

| Role | Who uses it | May |
|---|---|---|
| `commons_app` | the API | read and write the rows a request may touch, subject to row-level security. No `DELETE` on a person's records, no DDL. |
| `commons_worker` | the jobs | read every row of the tables its work needs, and write the rows a job produces. No `DELETE`. |
| `commons_migrator` | the migration runner | own the schema, and the only role that may run DDL. |

`commons_app` and `commons_worker` are created by Core (`coe-dsai-tilp/pgdb`,
`src/core/migrations`: the baseline and `20261223190000_access_check.sql`).
`migrations/20261221000100_runtime_roles.sql` only sets their limits: no
`CREATE` on the schema, and a statement timeout. `commons_migrator` is created by
an operator, once, outside a migration, because creating a role and handing over
table ownership needs superuser rights:

```sql
CREATE ROLE commons_migrator LOGIN PASSWORD '…';
GRANT CREATE ON SCHEMA public TO commons_migrator;
-- then, as the current owner, hand over every table, sequence and function
REASSIGN OWNED BY postgres TO commons_migrator;   -- adjust to the real owner
```

The migration runner connects as `commons_migrator`. The API and the workers
never do.

## Statement timeouts

Set on the role, so every connection the service opens inherits it:

```sql
ALTER ROLE commons_app    SET statement_timeout = '15s';
ALTER ROLE commons_worker SET statement_timeout = '120s';
```

`20261221000100_runtime_roles.sql` tries this and raises a notice instead of
failing when the migrating role is not allowed to alter another role. Run the two
statements as a superuser if the notice appears.

## Connections

The API, the workers and the forum each hold a pool against one PostgreSQL. Put
a pooler in front of it (pgbouncer, transaction mode) and set the pool sizes
explicitly. Transaction mode is compatible with the `SET LOCAL` that the row
policies and the identity triggers rely on, because those are set inside the
transaction that uses them. This is deployment work, not migration work, so it
is recorded here and in `docs/updates/`.

## What the application role is still trusted with

- It can `UPDATE` any column of a row it can see. Column rules (which fields a
  learner may change) stay in the API. Row-level security decides rows.
- It can read `role`, `course`, `run`, `org` and `platform_setting` without a
  policy. Those are not personal data. Settings that change behaviour
  (`onboarding_window`, the reserved-slug list) are gated in the API by
  `setting.update`.
- It reaches the audit log only through `audit_event`, where the policy is. Core
  takes away its rights on the monthly partitions.
