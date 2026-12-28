# rbac

The RBAC layer for the course platform in
[`coe-dsai-tilp/commons`](https://github.com/coe-dsai-tilp/commons): roles and
grants, the permission check, the row-level security that backs it in the
database, and the tests that hold it down.

Team 1 owns this (RBAC, migration, testing). The platform itself lives in
`commons`. This repository holds the part of it Team 1 is responsible for, in a
form the other teams can take without waiting for a merge into `src/`.

## What is here

| Path | What it is |
|---|---|
| `migrations/` | Ten dbmate migrations, in the format of `commons/docs/conduct-migrations.md`. They apply on top of Core, `coe-dsai-tilp/pgdb`'s `src/core/migrations`. |
| `tests/rbac.sql` | 66 checks: the permission check, grant integrity, and row-level security as each database role. |
| `tests/run.sh` | Applies Core and the migrations to a throwaway PostgreSQL, rolls every migration back, proves the rollback left nothing of this repository behind and that Core's rights survived it, applies them again, then runs the checks. |
| `docs/rbac.md` | Roles, permissions, scopes, and how one check is made. |
| `docs/db-roles.md` | The three database roles and what each may do. |
| `docs/handoff.md` | What this layer expects from the other teams, and which review findings belong to them. |
| `docs/updates/` | One status and todo entry per working day, for the morning collation. |

## Run the tests

Needs PostgreSQL server binaries (`initdb`, `pg_ctl`, `psql`) and a checkout of
`coe-dsai-tilp/pgdb` beside this repository, because the checks run on Core's own
migrations and not on a copy of them. With `pgserver` the binaries come with the
package:

    pip install pgserver
    git clone https://github.com/coe-dsai-tilp/pgdb ../pgdb
    sh tests/run.sh

`CORE_SRC` names another checkout:

    CORE_SRC=/path/to/pgdb sh tests/run.sh

Against a database you already have:

    DATABASE_URL=postgresql://user@host/db sh tests/run.sh

Last run: PostgreSQL 16.16 and 18.7, Core's 27 migrations applied first, 10
migrations applied, rolled back and applied again, 66 checks passed, and the
permission functions and their grants still there after the rollback.

## Status

The migrations and the tests pass. What is not done is in `docs/updates/`.

Branches: `master` is what sir seeded. `develop` is where team work merges.
