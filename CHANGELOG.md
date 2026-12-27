# Changelog

All notable changes to this repository. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow
[Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-26

First release. This is the layer the rest of the platform builds on: the
permission check, the row-level policies behind it, the migration that puts them
on Core, and the tests that hold them down. It applies on Core
(`coe-dsai-tilp/pgdb`, `src/core/migrations`) and does not apply without it.

No earlier version was released. The 0.1.0 entry below was written on 21 December
and never tagged. Between it and this release the layer stopped carrying its own
copy of the permission functions and of the worker role, which Core owns, and the
policies on `role_grant` were fixed to check the whole scope chain.

Verified at this version: `tests/run.sh` with Core at `develop` plus
`coe-dsai-tilp/pgdb#27` (28 migrations), 66 checks in `tests/rbac.sql` and 20 in
`tests/role_grant_scope_app.sql`, every migration rolled back and applied again
in between, and the permission functions and their grants still in place after
the rollback. The workflow runs the same script on
PostgreSQL 16 and 18, and it was green on both on the commit this branch starts
from.

### Added

- `tests/role_grant_scope_app.sql`: 20 checks on the `role_grant` policies, run
  as a real non-superuser login that is only a member of `commons_app`. A Course
  moderator's `role.read` and `role.grant:*` reach a Run in their Course and not
  a Run in another Course of the same Org; an Org admin's reach both Courses of
  their Org and not another Org; a learner sees only their own grant and cannot
  grant; a grant records the caller as `granted_by` and nobody can claim another
  grantor; platform `role.update` still overrides the scoped permission.
- `tests/run.sh` creates that login for the run and connects as it, so the scope
  checks are made by a least-privilege connection and not by `SET ROLE` from a
  superuser. With `DATABASE_URL` the login's URL is derived from it;
  `RBAC_SCOPE_TEST_DATABASE_URL` and `RBAC_SCOPE_TEST_PASSWORD` override it.
- `docs/updates/2026-12-23-rbac-core.md`, the status entry for the move onto Core.
- A check in `tests/run.sh` that fails when a rollback takes Core's five
  permission functions, either runtime role's `EXECUTE` on them, or
  `commons_worker`'s `USAGE` on schema `public`.

### Changed

- Core is `coe-dsai-tilp/pgdb`, `src/core/migrations`, applied first and whole.
  `tests/run.sh` reads it from `../pgdb` or `CORE_SRC` and stops with a message
  when it is not there. The migrations here are additive and sit on Core's
  tables; they no longer build a copy of them.
- The workflow checks out `coe-dsai-tilp/pgdb` at `develop` and runs the checks on
  PostgreSQL 16 and 18.
- `docs/db-roles.md` points at Core for `commons_app` and `commons_worker`, and
  keeps the operator's steps for `commons_migrator`, which Core cannot create.
- The ten migrations apply to Core as it is today, so a Core change that breaks
  this layer fails here rather than in a copy of the schema.

### Removed

- `20261221000500_access_check.sql`. The five functions are Core's
  (`20261223190000_access_check.sql` of `pgdb`), so the file could not apply: it
  stopped on `CREATE FUNCTION`.
- `tests/fixture/`, the trimmed copy of Core's tables. With Core applied for real
  it was a second schema for the same tables.
- The `EXECUTE` grants and revokes on the five permission functions in
  `20261221000700_db_grants.sql`, and the creation of `commons_worker` with its
  `USAGE` in `20261221000100_runtime_roles.sql`. Core makes them, and a rollback
  of this repository must not take them away.

### Fixed

- Everyone with `content.read` could read the enrolments, attempts, progress and
  certificates of a Run, and change its attempts and progress. That is every
  learner of the Run, and through `run_auditor` everyone who signs in. Staff now
  need `run.write` on the Run.
- An ended grant can no longer be brought back with a later `valid_to`.
- `org_admin` and `platform_admin` can appoint a `grievance_officer`.
- `idempotency_key` and `audit_event` have row-level security.
- The three policies on `role_grant` passed only the grant's own scope to the
  check, so `role.read` held at a Course or an Org did not cover the grants made
  at a Run inside it. A Run grant now goes through `run_scope_has()`, and a
  Course grant carries its Course's Org, so select, insert and update all check
  the whole chain.
- Each Run in `tests/rbac.sql` carries a revision naming `item-1`. Core refuses a
  progress row for an item that is not in the Run's latest revision, so the
  checks were building a Run Core would never hold.
- Two rollback lines no longer re-grant what Core withholds:
  `20261221000100_runtime_roles.sql`'s down no longer gives `commons_app`
  `CREATE` on schema `public`, and `20261221000700_db_grants.sql`'s down no
  longer gives it `DELETE` on `app_user`, `consent` or `role_grant`. After a
  rollback the rights Core made are exactly the rights that remain.

## [0.1.0] - 2026-12-21

First version. Team 1's RBAC layer for the course platform in
`coe-dsai-tilp/commons`, written against the deep review of 20 December 2026.

### Added

- `access_check(user, permission, scope_chain)`, the permission check of
  `commons/docs/api-internal.md`, with `role_has()` and `run_scope_has()` under
  it.
- `user_permissions(user, names)`, the query behind `GET /users/me/permissions`.
- The `grievance_officer` role, and the forum permissions the forum service
  needs: `grievance.handle`, `post.read`, `post.create`, `post.moderate`,
  `report.handle`, `infraction.record`, `note.create`, `note.read`.
- Row-level security on `app_user`, `role_grant`, `user_org_verification`,
  `consent`, `notice`, `enrolment`, `progress`, `attempt` and `certificate`.
- The `commons_worker` role, and the grants that split the application role from
  the worker role.
- A partial unique index on open role grants, and a trigger that keeps a grant's
  identity fixed and refuses to reopen an ended grant.
- A permission grammar check and a GIN index on `role.permissions`.
- `tests/`: a fixture of the Core tables, the platform's role seed, 41 checks,
  and a runner that applies, rolls back, re-applies and checks.
- `.github/workflows/tests.yml`, so the checks run on every push.
- `docs/rbac.md`, `docs/db-roles.md`, `docs/handoff.md`, and
  `docs/updates/2026-12-21-rbac.md`.

### Changed

- A User cannot make themselves `active` again after suspension or erasure: a
  trigger refuses it, because a row policy cannot see the old row.
- The permission check no longer depends on the API remembering to make it. A
  missed check returns no rows instead of another person's enrolment.

[1.0.0]: https://github.com/coe-dsai-tilp/rbac/releases/tag/v1.0.0
[0.1.0]: https://github.com/coe-dsai-tilp/rbac/releases/tag/v0.1.0
