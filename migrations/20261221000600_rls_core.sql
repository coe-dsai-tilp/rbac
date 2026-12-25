-- Row-level security for the tables that hold a person's data.
--
-- The forum has had this from its first migration (src/forum/migrations/
-- 20261216000400_rls.sql). Core did not: the application role held
-- SELECT/INSERT/UPDATE/DELETE on every table with nothing in the database
-- behind it, so one missed check in the API reached every enrolment,
-- certificate and profile. This closes that, in the same shape the forum uses:
--
--   * the application role (commons_app) is subject to the policies;
--   * the worker role (commons_worker) sees every row, because the jobs run
--     outside a person's request;
--   * the tables do not use FORCE ROW LEVEL SECURITY, so the owner's SECURITY
--     DEFINER functions and the triggers can still read and write;
--   * a table that belongs to a parent row (progress, attempt, certificate)
--     is visible exactly when its parent is, so one rule covers both.
--
-- Column-level rules (which fields a learner may change, which enrolment
-- states the API may set) stay in the API. RLS decides rows, not columns.

-- migrate:up
SET LOCAL lock_timeout = '5s';

ALTER TABLE app_user              ENABLE ROW LEVEL SECURITY;
ALTER TABLE role_grant            ENABLE ROW LEVEL SECURITY;
ALTER TABLE user_org_verification ENABLE ROW LEVEL SECURITY;
ALTER TABLE consent               ENABLE ROW LEVEL SECURITY;
ALTER TABLE notice                ENABLE ROW LEVEL SECURITY;
ALTER TABLE enrolment             ENABLE ROW LEVEL SECURITY;
ALTER TABLE attempt               ENABLE ROW LEVEL SECURITY;
ALTER TABLE progress              ENABLE ROW LEVEL SECURITY;
ALTER TABLE certificate           ENABLE ROW LEVEL SECURITY;

-- The worker sees and writes every row of every one of these tables.
CREATE POLICY app_user_worker              ON app_user              FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY role_grant_worker            ON role_grant            FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY user_org_verification_worker ON user_org_verification FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY consent_worker               ON consent               FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY notice_worker                ON notice                FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY enrolment_worker             ON enrolment             FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY attempt_worker               ON attempt               FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY progress_worker              ON progress              FOR ALL TO commons_worker USING (true) WITH CHECK (true);
CREATE POLICY certificate_worker           ON certificate           FOR ALL TO commons_worker USING (true) WITH CHECK (true);

-- app_user: your own row, or platform-wide `user.read`. An Org admin's
-- `user.read` is scoped to their Org and is checked by the API, which knows the
-- Org it is listing; a row policy has no Org to compare against.
CREATE POLICY app_user_select ON app_user FOR SELECT TO commons_app
  USING (id = core_uid() OR role_has(core_uid(), 'user.read', NULL, NULL, NULL));
CREATE POLICY app_user_insert ON app_user FOR INSERT TO commons_app
  WITH CHECK (id = core_uid());
CREATE POLICY app_user_update ON app_user FOR UPDATE TO commons_app
  USING (id = core_uid() OR role_has(core_uid(), 'user.correct_identity', NULL, NULL, NULL))
  WITH CHECK (id = core_uid() OR role_has(core_uid(), 'user.correct_identity', NULL, NULL, NULL));

-- role_grant: your own grants, or `role.read` at the grant's scope. For a
-- Run grant, its Course and Org are derived by Core's run_scope_has(). For a
-- Course grant, the Course's Org is looked up here. A grant is written only by
-- someone who may hand out that role (`role.grant:<role>`) at that scope, and
-- records them as `granted_by`.
CREATE POLICY role_grant_select ON role_grant FOR SELECT TO commons_app
  USING (
    user_id = core_uid()
    OR (
      scope_type = 'run'
      AND run_scope_has(core_uid(), 'role.read', scope_id)
    )
    OR (
      scope_type = 'course'
      AND role_has(core_uid(), 'role.read', NULL, scope_id,
        (SELECT c.org_id FROM course c WHERE c.id = role_grant.scope_id))
    )
    OR (
      scope_type = 'org'
      AND role_has(core_uid(), 'role.read', NULL, NULL, scope_id)
    )
    OR (
      scope_type = 'platform'
      AND role_has(core_uid(), 'role.read', NULL, NULL, NULL)
    )
  );
CREATE POLICY role_grant_insert ON role_grant FOR INSERT TO commons_app
  WITH CHECK (
    granted_by = core_uid()
    AND (
      role_has(core_uid(), 'role.update', NULL, NULL, NULL)
      OR (
        scope_type = 'run'
        AND run_scope_has(core_uid(),
          'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
          scope_id)
      )
      OR (
        scope_type = 'course'
        AND role_has(core_uid(),
          'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
          NULL, scope_id,
          (SELECT c.org_id FROM course c WHERE c.id = role_grant.scope_id))
      )
      OR (
        scope_type = 'org'
        AND role_has(core_uid(),
          'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
          NULL, NULL, scope_id)
      )
      OR (
        scope_type = 'platform'
        AND role_has(core_uid(),
          'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
          NULL, NULL, NULL)
      )
    )
  );
CREATE POLICY role_grant_update ON role_grant FOR UPDATE TO commons_app
  USING (
    role_has(core_uid(), 'role.update', NULL, NULL, NULL)
    OR (
      scope_type = 'run'
      AND run_scope_has(core_uid(),
        'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
        scope_id)
    )
    OR (
      scope_type = 'course'
      AND role_has(core_uid(),
        'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
        NULL, scope_id,
        (SELECT c.org_id FROM course c WHERE c.id = role_grant.scope_id))
    )
    OR (
      scope_type = 'org'
      AND role_has(core_uid(),
        'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
        NULL, NULL, scope_id)
    )
    OR (
      scope_type = 'platform'
      AND role_has(core_uid(),
        'role.grant:' || (SELECT r.name FROM role r WHERE r.id = role_grant.role_id),
        NULL, NULL, NULL)
    )
  )
  WITH CHECK (true);

-- user_org_verification: your own, or platform-wide `user.read`. Verified rows
-- are written by the verification job, not by the application role.
CREATE POLICY user_org_verification_select ON user_org_verification FOR SELECT TO commons_app
  USING (user_id = core_uid() OR role_has(core_uid(), 'user.read', NULL, NULL, NULL));

-- consent: your own, or `consent.read` (privacy officer). A guardian recording
-- consent for a minor names themselves in `given_by`.
CREATE POLICY consent_select ON consent FOR SELECT TO commons_app
  USING (user_id = core_uid() OR role_has(core_uid(), 'consent.read', NULL, NULL, NULL));
CREATE POLICY consent_insert ON consent FOR INSERT TO commons_app
  WITH CHECK (user_id = core_uid() OR given_by = core_uid());

-- notice: your own. Notices are written by the notice job, so the application
-- role reads and never writes.
CREATE POLICY notice_select ON notice FOR SELECT TO commons_app
  USING (user_id = core_uid());

-- enrolment: your own, or staff who may read the Run's content. Staff covers a
-- grant at the Run, its Course or its Org, which is why the Run's Course and
-- Org are looked up rather than copied onto the enrolment.
CREATE POLICY enrolment_select ON enrolment FOR SELECT TO commons_app
  USING (
    user_id = core_uid()
    OR run_scope_has(core_uid(), 'content.read', run_id)
    OR run_scope_has(core_uid(), 'run.write', run_id)
  );
CREATE POLICY enrolment_insert ON enrolment FOR INSERT TO commons_app
  WITH CHECK (
    (user_id = core_uid() AND source = 'self')
    OR run_scope_has(core_uid(), 'run.write', run_id)
  );
CREATE POLICY enrolment_update ON enrolment FOR UPDATE TO commons_app
  USING (user_id = core_uid() OR run_scope_has(core_uid(), 'run.write', run_id))
  WITH CHECK (
    (user_id = core_uid() AND status IN ('enrolled', 'withdrawn'))
    OR run_scope_has(core_uid(), 'run.write', run_id)
  );

-- progress, attempt, certificate: visible when their enrolment is. The
-- subselect is itself filtered by the enrolment policies, so this one rule
-- gives a learner their own rows and staff the rows of Runs they work on.
CREATE POLICY progress_select ON progress FOR SELECT TO commons_app
  USING (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = progress.enrolment_id));
CREATE POLICY progress_insert ON progress FOR INSERT TO commons_app
  WITH CHECK (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = progress.enrolment_id));
CREATE POLICY progress_update ON progress FOR UPDATE TO commons_app
  USING (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = progress.enrolment_id))
  WITH CHECK (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = progress.enrolment_id));

CREATE POLICY attempt_select ON attempt FOR SELECT TO commons_app
  USING (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = attempt.enrolment_id));
CREATE POLICY attempt_insert ON attempt FOR INSERT TO commons_app
  WITH CHECK (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = attempt.enrolment_id));
CREATE POLICY attempt_update ON attempt FOR UPDATE TO commons_app
  USING (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = attempt.enrolment_id))
  WITH CHECK (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = attempt.enrolment_id));

-- A certificate is issued by the certificate job. The application role reads
-- it, through the same enrolment rule.
CREATE POLICY certificate_select ON certificate FOR SELECT TO commons_app
  USING (EXISTS (SELECT 1 FROM enrolment e WHERE e.id = certificate.enrolment_id));

-- A rule a row policy cannot express: nobody makes themselves active again.
-- The API may move a User to `erasure_pending` on their own request, so only
-- the move back to `active` is refused. A job, which has no caller, still can.
CREATE FUNCTION app_user_no_self_reactivation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status <> 'active' AND NEW.status = 'active' AND core_uid() = OLD.id THEN
    RAISE EXCEPTION 'status-not-self-changeable' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER app_user_40_no_self_reactivation BEFORE UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_no_self_reactivation();

-- migrate:down
SET LOCAL lock_timeout = '5s';

DROP TRIGGER app_user_40_no_self_reactivation ON app_user;
DROP FUNCTION app_user_no_self_reactivation();
DROP POLICY certificate_select ON certificate;
DROP POLICY attempt_update ON attempt;
DROP POLICY attempt_insert ON attempt;
DROP POLICY attempt_select ON attempt;
DROP POLICY progress_update ON progress;
DROP POLICY progress_insert ON progress;
DROP POLICY progress_select ON progress;
DROP POLICY enrolment_update ON enrolment;
DROP POLICY enrolment_insert ON enrolment;
DROP POLICY enrolment_select ON enrolment;
DROP POLICY notice_select ON notice;
DROP POLICY consent_insert ON consent;
DROP POLICY consent_select ON consent;
DROP POLICY user_org_verification_select ON user_org_verification;
DROP POLICY role_grant_update ON role_grant;
DROP POLICY role_grant_insert ON role_grant;
DROP POLICY role_grant_select ON role_grant;
DROP POLICY app_user_update ON app_user;
DROP POLICY app_user_insert ON app_user;
DROP POLICY app_user_select ON app_user;
DROP POLICY certificate_worker ON certificate;
DROP POLICY progress_worker ON progress;
DROP POLICY attempt_worker ON attempt;
DROP POLICY enrolment_worker ON enrolment;
DROP POLICY notice_worker ON notice;
DROP POLICY consent_worker ON consent;
DROP POLICY user_org_verification_worker ON user_org_verification;
DROP POLICY role_grant_worker ON role_grant;
DROP POLICY app_user_worker ON app_user;

ALTER TABLE certificate           DISABLE ROW LEVEL SECURITY;
ALTER TABLE progress              DISABLE ROW LEVEL SECURITY;
ALTER TABLE attempt               DISABLE ROW LEVEL SECURITY;
ALTER TABLE enrolment             DISABLE ROW LEVEL SECURITY;
ALTER TABLE notice                DISABLE ROW LEVEL SECURITY;
ALTER TABLE consent               DISABLE ROW LEVEL SECURITY;
ALTER TABLE user_org_verification DISABLE ROW LEVEL SECURITY;
ALTER TABLE role_grant            DISABLE ROW LEVEL SECURITY;
ALTER TABLE app_user              DISABLE ROW LEVEL SECURITY;
