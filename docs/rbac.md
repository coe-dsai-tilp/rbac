# The RBAC layer

How a permission is decided, and where the decision is enforced.

Source of truth for the design is `commons`: `docs/data-model.md` (Role, Role
grant), `docs/api.md` section 2, `docs/api-internal.md` (`GET
/users/me/permissions`). This document says how those decisions are written
down in the database, and what changed to make them work.

## The two layers

A check is made twice, as the architecture asks.

1. **The API** (`commons/src/API`, `coe-dsai-tilp/api`) calls one function,
   `access_check(user, permission, scope_chain)`, before it acts. Code checks
   permissions on a resource, never role names.
2. **The database** applies the same rules to rows, through row-level
   security. A missed check in the API returns nothing instead of another
   person's enrolment.

The forum is a separate service. It asks Core `GET /users/me/permissions` with
the caller's own token and stores the answer for one request. Its own
row-level security then uses that list (`forum_has`), so the two services agree
without the forum reading Core's tables.

## Roles and permissions

A role is a named list of permissions and nothing else. A grant gives a User a
role at one scope.

The permission list is the one in `commons/docs/data-model.md`, "Roles". This
repository seeds it and adds what the forum needs:

| Role | Scope | Permissions added here |
|---|---|---|
| `grievance_officer` | platform, org | new role: `grievance.handle` |
| `learner` | run | `post.read` |
| `author` | run, course, org | `post.read`, `note.create` |
| `course_moderator` | run, course, org | `post.read`, `note.create` |
| `forum_moderator` | run, course, org | `post.read`, `post.create`, `post.moderate`, `report.handle`, `infraction.record` |
| `org_admin` | org | `post.read`, `note.create`, `role.grant:grievance_officer` (it holds everything `course_moderator` holds) |
| `platform_admin` | platform | `note.create`, `note.read`, `infraction.record`, `role.grant:grievance_officer` |

`grievance_officer` is the role the forum needs to give a grievance a human
owner. Under the IT Rules that workflow is a legal duty, and until this role
existed a grievance had nobody to go to.

The migration adds permissions to a role and never resets one. A role changed
through the API keeps its changes.

## Scope

A grant covers its own scope and everything below it:

    platform  >  org  >  course  >  run

A check passes when the User holds the permission at the resource's Run, its
Course, its Org, or at platform level. An Org grant does not reach platform
scope, and one Org's grant does not reach another Org.

## The check

```sql
access_check(p_user uuid, p_permission text, p_chain jsonb) returns boolean
```

`p_chain` is the scope chain the API already holds, most specific first:

```json
[{"type":"run","id":"…"},{"type":"course","id":"…"},{"type":"org","id":"…"},{"type":"platform"}]
```

A level the caller is not asking about is left out of the array.

Two smaller functions sit under it, for code that has a row and not a chain:

- `role_has(user, permission, run, course, org)` is the rule itself. It reads
  `role_grant` through a `SECURITY DEFINER` function owned by the schema owner,
  so a caller who may not read grants can still be checked, and a row policy
  that calls it does not recurse.
- `run_scope_has(user, permission, run)` looks up the Run's Course and Org and
  calls `role_has`. Row policies on tables that carry only a `run_id` use it.

A grant counts when all of these hold: the User is `active`, the grant has
started, it has not ended, its scope is in the chain, and its role lists the
permission. A suspended User therefore holds nothing, which is what
`docs/api-internal.md` says the forum should be told.

## GET /users/me/permissions

```sql
user_permissions(p_user uuid, p_names text[] default null)
  returns table (permission text, scope_type text, scope_id uuid)
```

Roles expanded, one row per permission and scope, for the caller named. A
suspended User gets no rows: the empty list with the suspended mark that
`docs/api-internal.md` describes.

## Grants are appended to, never rewritten

- One open grant per user, role and scope. A partial unique index enforces it.
  Without that, two open grants can exist, ending one leaves the other in
  force, and a "removed" user keeps the permission.
- A grant's user, role, scope, `granted_by` and `valid_from` never change after
  it is written.
- An ended grant is never reopened, also not by a later `valid_to`. Grant again
  instead, so the audit trail shows both the end and the new grant.
- Nothing deletes a grant. Both runtime roles are refused `DELETE`.

## What row-level security covers

Enabled on the tables that hold a person's data, with the application role
subject to the policies and the worker role exempt:

| Table | The application role sees |
|---|---|
| `app_user` | own row, or every row with platform `user.read` |
| `role_grant` | own grants, or grants with `role.read` at their scope |
| `user_org_verification` | own rows |
| `consent` | own rows, or every row with `consent.read` |
| `notice` | own rows. Notices are written by the notice job, so the application role reads and never writes |
| `enrolment` | own rows, or the rows of a Run where the caller has `run.write`. Not `content.read`: everyone gets that at sign-in |
| `progress`, `attempt`, `certificate` | rows whose enrolment is visible |
| `idempotency_key` | own rows |
| `audit_event` | rows inside the scope of their `audit.read`. Everyone may add one, as themselves or as the system |

Writing follows the same shape: a User enrols themselves, and only staff with
`run.write` on the Run enrol or change somebody else. A grant is written only
by a holder of `role.grant:<role>` at that scope, and records them as
`granted_by`.

Two limits are deliberate:

- **Column rules stay in the API.** Row-level security decides rows, not
  columns. The one exception is the rule that a User cannot make themselves
  `active` again after suspension or erasure: a trigger refuses it, because a
  row policy cannot see the old row. Which fields a learner may change, and which enrolment states the
  API may set, are checked there. The `certified` state that
  `docs/api.md` 5.7 defines is a schema change (see `docs/handoff.md`).
- **Org-scoped `user.read` is checked by the API.** A row policy on `app_user`
  has no Org to compare against, so the policy covers your own row and
  platform-wide `user.read`; listing Users inside an Org is the API's check.

## Tests

`tests/rbac.sql` runs 66 checks against a real PostgreSQL:

- the check itself: own Run, another Run, a Course grant covering its Run, an
  Org grant not reaching another Org or platform, an expired grant, a
  suspended User, `role.grant:<role>`, a grievance officer at their Org and not
  another, no caller at all;
- `GET /users/me/permissions`, including the empty list for a suspended User;
- grant integrity: a duplicate open grant, ending one and granting again,
  reopening an ended grant, moving a grant to another role;
- a User with only `run_auditor`, the role everyone gets at sign-in, and two
  learners in the same Run;
- who reads the audit log, and who appoints a grievance officer;
- row-level security as the application role and as the worker: what each one
  sees, and the writes each is refused.
