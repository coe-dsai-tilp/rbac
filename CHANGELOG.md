# Changelog

All notable changes to this repository. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Changed

- Core is `coe-dsai-tilp/pgdb`, `src/core/migrations`, and it is applied first.
  `tests/run.sh` reads it from `../pgdb` or from `CORE_SRC`, and the workflow
  checks it out. `tests/fixture/` is gone: the trimmed copy of Core had become a
  second schema for the same tables.

### Removed

- `20261221000500_access_check.sql`. The permission functions are Core's now
  (`20261223190000_access_check.sql` of `pgdb`).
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
- The checks run on the real Core schema. Each Run in `tests/rbac.sql` carries a
  revision naming `item-1`, because Core refuses a progress row for an item that
  is not in the Run's latest revision.
- `tests/run.sh` fails if a rollback takes Core's permission functions, either
  role's `EXECUTE` on them, or `commons_worker`'s `USAGE` on the schema.
- Two rollback lines no longer re-grant what Core withholds:
  `20261221000100_runtime_roles.sql`'s down no longer gives `commons_app`
  `CREATE` on schema `public`, and `20261221000700_db_grants.sql`'s down no
  longer gives it `DELETE` on `app_user`, `consent` or `role_grant`.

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

[0.1.0]: https://github.com/coe-dsai-tilp/rbac/releases/tag/v0.1.0
