# rbac

The RBAC layer for the course platform in
[`coe-dsai-tilp/commons`](https://github.com/coe-dsai-tilp/commons): roles and
grants, the permission check, the row-level security that backs it in the
database, and the tests that hold it down.

Team 1 owns this (RBAC, migration, testing). The platform itself lives in
`commons`. This repository holds the part of it Team 1 is responsible for, in a
form the other teams can take without waiting for a merge into `src/`.

Version 1.0.0. `CHANGELOG.md` says what is in it, and `HANDOVER.md` is what to
read before you change a policy.

## What is here

| Path | What it is |
|---|---|
| `VERSION` | the version of this layer |
| `migrations/` | Ten dbmate migrations, in the format of `commons/docs/conduct-migrations.md`. They apply on top of Core, `coe-dsai-tilp/pgdb`'s `src/core/migrations`, and do not apply without it. |
| `tests/rbac.sql` | 66 checks: the permission check, grant integrity, and row-level security as each database role. |
| `tests/role_grant_scope_app.sql` | 20 checks on the `role_grant` policies, made by a real non-superuser login that is only a member of `commons_app`. |
| `tests/run.sh` | Applies Core and the migrations to a throwaway PostgreSQL, rolls every migration back, proves the rollback left nothing of this repository behind and that Core's rights survived it, applies them again, then runs both sets of checks. |
| `docs/rbac.md` | Roles, permissions, scopes, and how one check is made. |
| `docs/db-roles.md` | The three database roles and what each may do. |
| `docs/handoff.md` | What this layer expects from the other teams, and which review findings belong to them. |
| `docs/updates/` | One status and todo entry per working day, for the morning collation. |

## Requirements

- PostgreSQL 16 or 18, which is the CI matrix. The runner needs the server
  binaries (`initdb`, `pg_ctl`, `psql`) or a `DATABASE_URL` pointing at a
  database you may create roles in.
- A checkout of `coe-dsai-tilp/pgdb` at `develop`, beside this repository or
  named by `CORE_SRC`, because the checks run on Core's own migrations and not on
  a copy of them.
- `python3`, which `tests/run.sh` uses to generate the test login's password and
  to derive its URL from `DATABASE_URL`.

## Run the tests

With `pgserver` the PostgreSQL binaries come with the package:

    pip install pgserver
    git clone https://github.com/coe-dsai-tilp/pgdb ../pgdb
    sh tests/run.sh

`CORE_SRC` names another checkout:

    CORE_SRC=/path/to/pgdb sh tests/run.sh

Against a database you already have:

    DATABASE_URL=postgresql://user@host/db sh tests/run.sh

The run prints one line per check and ends with
`OK: 10 migrations on <n> of Core`.

Last run, at 1.0.0: PostgreSQL 16.2 with Core at `develop` plus
`coe-dsai-tilp/pgdb#27` (28 migrations), the ten migrations applied, rolled back
and applied again, the rollback clean, Core's five permission functions and both
roles' `EXECUTE` on them still in place, 66 checks and 20 checks passed. The
workflow ran the same script green on PostgreSQL 16 and 18 on the commit this
branch starts from.

## Apply it

1. Apply Core first, whole: `pgdb/src/core/migrations`. The audit and
   idempotency policies depend on `coe-dsai-tilp/pgdb#27`: on a Core without it,
   `audit_event` is still readable in full by naming a monthly partition, because
   the policy is on the parent table only.
2. Apply the ten files in `migrations/` in filename order, as the schema owner.
   `20261221000500` is missing on purpose; that migration was removed when the
   permission functions moved into Core.
3. Make sure the API sets `commons.user_id` in each transaction. Until it does,
   `commons_app` sees none of the rows the policies cover.

`HANDOVER.md` has the detail, including the role the migration runner connects
as and what a rollback has to leave behind.

## Where the policies live

Every row-level policy is in `migrations/20261221000600_rls_core.sql`, on
`app_user`, `role_grant`, `user_org_verification`, `consent`, `notice`,
`enrolment`, `progress`, `attempt` and `certificate`, and in
`migrations/20261227100300_rls_audit_and_keys.sql`, on `idempotency_key` and
`audit_event`. The application role is subject to them and the worker role is
not, and a row that belongs to a parent (`progress`, `attempt`, `certificate`) is
visible exactly when its parent is. The rules in prose are in `docs/rbac.md`; the
grant rules, the scope chain and the permission check itself are Core's, in
`pgdb`.

## Status

The migrations and the tests pass on Core as it stands. What is not done, and
why, is in `docs/updates/` and in the last section of `HANDOVER.md`.

Branches: `master` is what sir seeded. `develop` is where team work merges.
