# Changelog

All notable changes to this repository. The format is
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `CORE_SRC=…/commons tests/run.sh`, which runs the checks against a real
  `commons` checkout instead of the trimmed fixture.

### Fixed

- The checks run on the real Core schema. Each Run in `tests/rbac.sql` now
  carries a revision naming the item its progress rows use; Core refuses
  progress for an item outside the Run's latest revision, so the suite stopped
  at its first progress insert on a real Core database.
- `tests/fixture/core.sql` carries Core's revision-integrity guards, so the
  fixture refuses the data Core refuses instead of accepting more.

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
