-- What each runtime role may read and write, now that the tables and the
-- permission functions exist (20261221000100_runtime_roles.sql creates the
-- roles themselves).
--
-- The default privileges in the baseline grant SELECT/INSERT/UPDATE/DELETE on
-- every new table to commons_app. This takes back what the application role has
-- no business writing, and gives the worker exactly what its jobs need.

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

-- The permission functions are called by both runtime roles, and by nobody
-- else.
GRANT EXECUTE ON FUNCTION core_uid() TO commons_app, commons_worker;
GRANT EXECUTE ON FUNCTION role_has(uuid, text, uuid, uuid, uuid) TO commons_app, commons_worker;
GRANT EXECUTE ON FUNCTION run_scope_has(uuid, text, uuid) TO commons_app, commons_worker;
GRANT EXECUTE ON FUNCTION access_check(uuid, text, jsonb) TO commons_app, commons_worker;
GRANT EXECUTE ON FUNCTION user_permissions(uuid, text[]) TO commons_app, commons_worker;

-- migrate:down
SET LOCAL lock_timeout = '5s';

REVOKE EXECUTE ON FUNCTION user_permissions(uuid, text[]) FROM commons_app, commons_worker;
REVOKE EXECUTE ON FUNCTION access_check(uuid, text, jsonb) FROM commons_app, commons_worker;
REVOKE EXECUTE ON FUNCTION run_scope_has(uuid, text, uuid) FROM commons_app, commons_worker;
REVOKE EXECUTE ON FUNCTION role_has(uuid, text, uuid, uuid, uuid) FROM commons_app, commons_worker;
REVOKE EXECUTE ON FUNCTION core_uid() FROM commons_app, commons_worker;

REVOKE INSERT ON consent FROM commons_worker;
REVOKE INSERT, UPDATE ON certificate, notice, progress, attempt, enrolment FROM commons_worker;
REVOKE SELECT ON app_user, org, course, run, enrolment, role, role_grant,
                  platform_setting, consent, notice
  FROM commons_worker;

GRANT DELETE ON app_user, role, role_grant, enrolment, attempt, progress,
                certificate, notice, consent, user_org_verification, org, course, run
  TO commons_app;
GRANT INSERT, UPDATE, DELETE ON certificate, notice, user_org_verification TO commons_app;
