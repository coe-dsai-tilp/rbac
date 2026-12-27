-- Row-level security for the two tables that had none: the saved answers of the
-- API, and the audit log.

-- migrate:up
SET LOCAL lock_timeout = '5s';

ALTER TABLE idempotency_key ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_event     ENABLE ROW LEVEL SECURITY;

CREATE POLICY idempotency_key_worker ON idempotency_key FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY audit_event_worker     ON audit_event     FOR ALL TO commons_worker USING (true) WITH CHECK (true);

CREATE POLICY idempotency_key_own ON idempotency_key FOR ALL TO commons_app
  USING (user_id = core_uid()) WITH CHECK (user_id = core_uid());

-- Every request may add an event, as the caller or as the system. Reading needs audit.read, and an event without
-- an Org or Run is for the platform only (docs/api.md section 5.9). The subqueries
-- run once per query, not once per row.
CREATE POLICY audit_event_insert ON audit_event FOR INSERT TO commons_app
  WITH CHECK (actor_user_id IS NULL OR actor_user_id = core_uid());
CREATE POLICY audit_event_select ON audit_event FOR SELECT TO commons_app
  USING (
    (SELECT role_has(core_uid(), 'audit.read', NULL, NULL, NULL))
    OR org_id IN (SELECT p.scope_id FROM user_permissions(core_uid(), ARRAY['audit.read']) p
                   WHERE p.scope_type = 'org')
    OR run_id IN (SELECT p.scope_id FROM user_permissions(core_uid(), ARRAY['audit.read']) p
                   WHERE p.scope_type = 'run')
    OR run_id IN (SELECT r.id FROM run r
                    JOIN user_permissions(core_uid(), ARRAY['audit.read']) p
                      ON p.scope_type = 'course' AND p.scope_id = r.course_id)
  );

-- migrate:down
SET LOCAL lock_timeout = '5s';

DROP POLICY audit_event_select ON audit_event;
DROP POLICY audit_event_insert ON audit_event;
DROP POLICY idempotency_key_own ON idempotency_key;
DROP POLICY audit_event_worker ON audit_event;
DROP POLICY idempotency_key_worker ON idempotency_key;

ALTER TABLE audit_event     DISABLE ROW LEVEL SECURITY;
ALTER TABLE idempotency_key DISABLE ROW LEVEL SECURITY;
