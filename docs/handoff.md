# What this layer needs, and what belongs to the other teams

The deep review of `commons` (20 December 2026) found 51 items. This is the part
that touches the RBAC layer, and where the rest sits.

## What the other teams take from here

| Who | Needs | Why |
|---|---|---|
| `coe-dsai-tilp/api` (Team 3) | a `pgx` implementation of `authz.Checker` that calls `access_check(user, permission, scope_chain)` | `internal/authz/authz.go` names this as the next step and has no implementation |
| `coe-dsai-tilp/api` (Team 3) | `GET /users/me/permissions`, built on `user_permissions(user, names)` | the forum cannot start without it (`docs/api-internal.md`) |
| `coe-dsai-tilp/api` (Team 3) | `src/API/internal.json` and the four internal calls | the forum's service credential allow-list is written against it |
| `coe-dsai-tilp/pgdb` (Team 4) | Core, applied before this layer | the migrations here are additive, and `tests/run.sh` reads Core from its `src/core/migrations` |
| the forum service | nothing new: the role, the permissions and the check now exist | `forum_has` already expects exactly these permission names |

## Review findings in this layer, now fixed

1. **Moderation and grievance had no path to a human.** The forum needs the
   `grievance_officer` role, `grievance.handle`, `access_check()` and
   `GET /users/me/permissions`. The first three are here; the call is Team 3's.
2. **Core had no row-level security while the forum had six tables of it.**
   Now on `app_user`, `role_grant`, `user_org_verification`, `consent`, `notice`,
   `enrolment`, `progress`, `attempt`, `certificate`, `idempotency_key` and
   `audit_event`.
3. **One database role for the API and the workers.** Now three, with the
   application role unable to delete or to run DDL.
4. **Duplicate role grants were allowed.** A partial unique index on open
   grants, and a trigger that keeps a grant's identity fixed and refuses to
   reopen an ended one.

## Review findings in this layer, not fixed here

- **A certificate can never be issued.** `enrolment.status` allows `enrolled`,
  `completed`, `withdrawn`, `removed`, and `docs/api.md` 5.7 sets `certified`.
  The CHECK has to change, and that is a schema change in Team 4's lane. A
  migration here would collide with theirs.
- **`app_user.email` has no unique constraint.** Same reason: a schema change
  in Team 4's lane.
- **Migrations have no runner and no deployment gate.** The role split is
  documented in `docs/db-roles.md`; the job definition is deployment work,
  outside this repository.

## One thing to decide

The forum's row-level security asks Core for `note.write` (`src/forum/migrations/
20261216000400_rls.sql`, `forum_can_create` and `forum_can_reply`). The design
does not grant `note.write`: `docs/data-model.md` makes it a rule on one note,
the author within the five-minute window, not a permission a role carries. As
seeded here, nobody holds `note.write`, so a staff note can never be created.
Either the forum asks for `note.create` there, or `note.write` becomes a granted
permission. That is a forum decision, not a Core one.

## Review findings in other lanes

| Finding | Lane |
|---|---|
| No runtime: no API process, no worker, no queue consumer | all teams, `commons` `src/` |
| `run.revisions` jsonb on the Run row makes it megabytes and serialises progress writes | Team 4 (`run_revision` table) |
| No cache contract on per-caller responses (`Vary: Authorization`) | Team 3 |
| No way to revoke a stolen token: no session table, no refresh, no denylist | Team 3 |
| No configuration reference, no readiness check, no service-unavailable problem type | Team 3 |
| No i18n, no problem-type to copy mapping, accessibility gaps, notice text copied into the UI instead of read from `notice_version` | Team 2 |
