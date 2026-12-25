-- What each runtime role may read and write, now that the tables exist
-- (20261221000100_runtime_roles.sql sets the limits on the roles themselves).
--
-- The default privileges in Core's baseline grant SELECT/INSERT/UPDATE/DELETE on
-- every new table to commons_app. This takes back what the application role has
-- no business writing, and gives the worker exactly what its jobs need.
--
-- The permission functions are Core's now, in
-- src/core/migrations/20261223190000_access_check.sql of coe-dsai-tilp/pgdb,
-- together with their EXECUTE grants. Nothing here grants or revokes them: a
-- rollback of this file must not take away rights this repository did not give.

-- migrate:up
SET LOCAL lock_timeout = '5s';

-- The application role writes only what a request writes. Everything else it
-- reads.
REVOKE INSERT, UPDATE, DELETE ON certificate, notice, user_org_verification FROM commons_app;

-- No row is ever deleted, by either role: history is ended, not removed.
REVOKE DELETE ON app_user, role, role_grant, enrolment, attempt, progress,
                 certificate, notice, consent, user_org_verification, org, course, run
  FROM commons_app, commons_worker;

-- The worker: reads the identity and catalogue it needs to address people and
-- resolve scopes, and writes the rows a job produces.
GRANT SELECT ON app_user, org, course, run, enrolment, role, role_grant,
                platform_setting, consent, notice
  TO commons_worker;
GRANT INSERT, UPDATE ON certificate, notice, progress, attempt, enrolment
  TO commons_worker;
GRANT INSERT ON consent TO commons_worker;

-- migrate:down
SET LOCAL lock_timeout = '5s';

REVOKE INSERT ON consent FROM commons_worker;
REVOKE INSERT, UPDATE ON certificate, notice, progress, attempt, enrolment FROM commons_worker;
REVOKE SELECT ON app_user, org, course, run, enrolment, role, role_grant,
                  platform_setting, consent, notice
  FROM commons_worker;

-- app_user, consent and role_grant are left out: Core's own migrations revoke
-- DELETE on them (20261211000100_identity.sql, 20261211000110_roles.sql), so
-- giving it back here would undo a rule Core set.
GRANT DELETE ON role, enrolment, attempt, progress,
                certificate, notice, user_org_verification, org, course, run
  TO commons_app;
GRANT INSERT, UPDATE, DELETE ON certificate, notice, user_org_verification TO commons_app;
