# Handover

What this repository is, how it fits the rest of the platform, and what to know
before you touch a policy. Read this before your first change here, and
`docs/rbac.md` before your first change to the rules themselves.

## What this repository is

Team 1's RBAC layer for the course platform: roles and the permissions they
carry, the grant that gives a User a role at one scope, the stored permission
check, the row-level security that applies the same rules to rows, the migration
that puts all of it on Core, and the tests that hold it down.

It is the authorization half of the platform. The catalogue, the learning tables
and the identity tables belong to Core; what may be read or written in them, and
by whom, is here.

Ten migrations, two test files, the runner, and the documents under `docs/`.
Nothing here is a service: there is no process to start and no endpoint to call.

## Where it sits

| Repository | Owns | This repository's relation to it |
|---|---|---|
| `coe-dsai-tilp/pgdb` | Core: the tables, the permission functions (`core_uid`, `role_has`, `run_scope_has`, `access_check`, `user_permissions`), and the `commons_app` and `commons_worker` roles | this layer applies on top of it, and does not apply without it |
| `coe-dsai-tilp/rbac` | this repository: the row-level policies, the grant rules, the forum's role seed, the tests | |
| `coe-dsai-tilp/api` | the API (Team 3): calls `access_check()` before it acts, sets `commons.user_id` in each transaction, and serves `GET /users/me/permissions` on `user_permissions()` | it consumes the check; without that call the policies still protect the rows, but nothing is decided in the API |
| `coe-dsai-tilp/commons` | the design: `docs/data-model.md` (Role, Role grant), `docs/api.md` section 2, `docs/api-internal.md` (`GET /users/me/permissions`), `docs/conduct-migrations.md` | the authority for what this layer should do |

Deployment order is Core, then these migrations, then the API. The migrations
here are additive: they add policies, indexes, a trigger, a check constraint and
role permissions, and they take back grants the application role should never
have had. They create no table.

## Applying the migrations

They are dbmate files: each has a `-- migrate:up` and a `-- migrate:down`
section, and the runner splits on those markers. `tests/run.sh` shows the split
it uses (`awk` over the two markers); any runner that does the same works.

1. Apply Core first, whole, from `pgdb/src/core/migrations`. Its versions are
   older than `20261221000100`, and `20261221000600_rls_core.sql` calls the
   permission functions that `20261223190000_access_check.sql` creates, so
   applying this repository first or interleaved fails. It must include
   `coe-dsai-tilp/pgdb#27`: the audit and idempotency policies depend on it, and
   on a Core without it `audit_event` is readable in full by naming a monthly
   partition, because the policy is on the parent table only.
2. Apply the ten files here in filename order:

   ```
   migrations/20261221000100_runtime_roles.sql
   migrations/20261221000200_role_permissions.sql
   migrations/20261221000300_role_grant_open_unique.sql
   migrations/20261221000400_seed_forum_roles.sql
   migrations/20261221000600_rls_core.sql
   migrations/20261221000700_db_grants.sql
   migrations/20261227100000_enrolment_staff_only.sql
   migrations/20261227100100_ended_grants_stay_ended.sql
   migrations/20261227100200_grant_grievance_officer.sql
   migrations/20261227100300_rls_audit_and_keys.sql
   ```

   `000500` is absent on purpose: `20261221000500_access_check.sql` was removed
   when the functions moved into Core. The gap is expected, not a lost file.
3. Connect as the schema owner. `docs/db-roles.md` names that role
   `commons_migrator` and gives the statements that create it, because creating a
   role and reassigning table ownership needs superuser rights and cannot happen
   inside a migration. The API and the workers never connect as it.
4. The row-level policies are live the moment `20261221000600` and
   `20261227100300` commit. Until the API sets `commons.user_id` in each
   transaction, `commons_app` sees no rows of `app_user`, `role_grant`,
   `user_org_verification`, `consent`, `notice`, `enrolment`, `progress`,
   `attempt`, `certificate`, `idempotency_key` or `audit_event`. Sequence the API
   change with these migrations.

Rollback is the `down` of each file, in reverse order. A rollback must leave
nothing of this repository behind and must leave Core's rights exactly as Core
made them; `tests/run.sh` checks both, and it will fail the run if it does not.

## Running the tests

```
pip install pgserver                       # only for the server binaries
git clone https://github.com/coe-dsai-tilp/pgdb ../pgdb
sh tests/run.sh
```

`CORE_SRC=/path/to/pgdb sh tests/run.sh` names another Core checkout. With
`DATABASE_URL=postgresql://user@host/db sh tests/run.sh` the script uses a
database you already have instead of a throwaway cluster; it creates a temporary
non-superuser login there and drops it at the end, and it refuses to run if a
role with that login's name already exists.

What the script does, in order: applies Core, applies the ten migrations, rolls
every one of them back, proves the rollback left no policy, function or index
behind and that Core's functions, their `EXECUTE` grants and
`commons_worker`'s `USAGE` survived, applies them again, runs `tests/rbac.sql`
(66 checks) under the migration connection, then creates the least-privilege
login, connects as it, and runs `tests/role_grant_scope_app.sql` (20 checks). It
prints one line per check, the two counts, and
`OK: 10 migrations on <n> of Core`.

The workflow `.github/workflows/tests.yml` runs the same script on PostgreSQL 16
and 18, with `pgdb` at `develop` checked out into the workspace. It runs on every
push and every pull request.

## What is deliberately not done

- **Column rules.** Which fields a learner may change, and which enrolment states
  the API may set, are checked in the API. Row-level security decides rows, not
  columns. The one transition it does enforce, suspension never returning to
  `active`, is a trigger because a row policy cannot see the old row.
- **Org-scoped `user.read`.** A policy on `app_user` has no Org to compare
  against, so it covers your own row and platform-wide `user.read`. Listing Users
  inside an Org is the API's check.
- **The certificate state.** `enrolment.status` has no `certified` value and
  `commons/docs/api.md` 5.7 sets it. That CHECK is Team 4's schema; a migration
  from here would collide with theirs.
- **`app_user.email` uniqueness.** Same reason, same lane.
- **A migration runner and a deployment gate.** The role split is documented in
  `docs/db-roles.md`; the job definition is deployment work and is not in this
  repository.
- **`commons_migrator`.** Created by an operator, once, outside a migration.
- **The forum's `note.write` question.** The forum's own policies ask Core for
  `note.write`, which the design does not grant to any role, so as seeded nobody
  can create a staff note. That is a forum decision, recorded in
  `docs/handoff.md`.
- **The API side of the check.** No `pgx` `authz.Checker` and no
  `GET /users/me/permissions` exist yet; both are Team 3's, and until they do the
  forum cannot start.

## Before you touch a policy

- **The owner bypasses the policies.** The tables do not use `FORCE ROW LEVEL
  SECURITY`, which is what lets the `SECURITY DEFINER` functions and the triggers
  read and write. Turning it on silently breaks the permission check. Policies
  apply to `commons_app`; `commons_worker` has an explicit `USING (true)` policy
  on each table because the jobs run outside a person's request.
- **`role_has()` does not walk up the scope tree.** It matches a grant at exactly
  the Run, Course or Org you name, or at platform. If you have a row and not a
  chain, call `run_scope_has()` for a Run (it looks up the Course and Org), and
  look up the Org yourself for a Course row, the way the `role_grant` policies do
  with `(SELECT c.org_id FROM course c WHERE c.id = ...)`. Passing only the row's
  own scope is the bug that was fixed in 1.0.0: a Course holder could not see
  grants made at a Run inside it.
- **`core_uid()` is the caller.** It reads `commons.user_id`, which the API sets
  per transaction with `set_config('commons.user_id', $1, true)`. Unset means
  nobody, and every policy then returns no rows. A test that forgets it looks
  like a policy that refuses everything.
- **A policy cannot see the old row.** Rules about a transition, not a state, go
  in a trigger.
- **Never grant or revoke what Core grants.** A rollback that re-grants, or takes
  away, a right Core made leaves the database in a state no migration describes.
  That drift has already happened twice in this repository; `tests/run.sh` now
  fails on it, and a new migration should not need to touch Core's rights at all.
- **Add the `down`.** Every policy, function, index, trigger and seed in the up
  needs its reversal in the down, in reverse order, or the rollback check fails.
- **Test at both levels.** A rule about who may see or write a row belongs in
  `tests/rbac.sql` (superuser connection, data it inserts itself). A rule about
  scope inheritance belongs in `tests/role_grant_scope_app.sql`, which runs as a
  real login that is only a member of `commons_app`; `SET ROLE` from a superuser
  proves nothing about a least-privilege connection.
- **The seed adds, it never resets.** `20261221000400_seed_forum_roles.sql` adds
  permissions to a role and never overwrites the list, because an operator may
  have changed a role through the API. Keep it that way.

## Where the policies live

All of them are in `migrations/20261221000600_rls_core.sql`, one `CREATE POLICY`
per table and per operation, named `<table>_<operation>` for the application role
and `<table>_worker` for the worker, and in
`migrations/20261227100300_rls_audit_and_keys.sql`, which adds the two tables
that had no policy before 1.0.0, `idempotency_key` and `audit_event`. The rules
in prose, table by table, are in `docs/rbac.md`. The roles and their limits are
in `docs/db-roles.md`. What the other teams take from here, and which review
findings are not ours, are in `docs/handoff.md`.
