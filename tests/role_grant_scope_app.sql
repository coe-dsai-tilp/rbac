-- Scope inheritance checks for role_grant policies. Run after rbac.sql has
-- seeded fixtures and after all Core + rbac RLS migrations are installed.
-- The caller must be a real non-superuser login that is only a member of
-- commons_app; tests/run.sh creates this login and connects with it directly.
\set ON_ERROR_STOP on
BEGIN;

CREATE FUNCTION pg_temp.ok(p_label text, p_condition boolean)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_condition IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL %', p_label;
  END IF;
  RAISE NOTICE 'PASS %', p_label;
END $$;

CREATE FUNCTION pg_temp.refused(p_label text, p_statement text, p_state text DEFAULT '42501')
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_statement;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = p_state THEN
      RAISE NOTICE 'PASS %', p_label;
      RETURN;
    END IF;
    RAISE EXCEPTION 'FAIL %: refused with % (%)', p_label, SQLSTATE, SQLERRM;
  END;
  RAISE EXCEPTION 'FAIL %: statement was allowed', p_label;
END $$;

-- Prove the session is a real least-privilege connection, not SET ROLE from
-- postgres or another superuser, and that it has only the commons_app grant.
SELECT session_user AS session_user, current_user AS current_user,
       (SELECT rolsuper FROM pg_roles WHERE rolname = session_user) AS is_superuser,
       (SELECT rolbypassrls FROM pg_roles WHERE rolname = session_user) AS bypasses_rls,
       (SELECT rolcreaterole FROM pg_roles WHERE rolname = session_user) AS can_create_roles,
       (SELECT rolcreatedb FROM pg_roles WHERE rolname = session_user) AS can_create_databases,
       pg_has_role(session_user, 'commons_app', 'MEMBER') AS member_of_commons_app,
       (SELECT count(*) FROM pg_auth_members
         WHERE member = (SELECT oid FROM pg_roles WHERE rolname = session_user)) AS role_memberships;

SELECT pg_temp.ok('real login is non-superuser, non-bypass and only a commons_app member',
  session_user = current_user
  AND NOT (SELECT rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb
             FROM pg_roles WHERE rolname = session_user)
  AND pg_has_role(session_user, 'commons_app', 'MEMBER')
  AND (SELECT count(*) FROM pg_auth_members
        WHERE member = (SELECT oid FROM pg_roles WHERE rolname = session_user)) = 1);
SELECT pg_temp.ok('real login begins with no commons.user_id', core_uid() IS NULL);

-- A Course moderator's role.read and role.grant:* are held at Course A. They
-- apply to Run A1, but not Run A3, which is in another Course in the same Org.
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000008', true);

SELECT pg_temp.ok('course moderator sees grants on a Run in their Course',
  (SELECT count(*) FROM role_grant
    WHERE scope_type = 'run'
      AND scope_id = 'a1000000-0000-0000-0000-000000000001') >= 3);
SELECT pg_temp.ok('course moderator cannot see grants on another Course Run in the same Org',
  (SELECT count(*) FROM role_grant
    WHERE scope_type = 'run'
      AND scope_id = 'a1000000-0000-0000-0000-000000000003') = 0);
SELECT pg_temp.ok('course moderator cannot read a learner profile through app_user RLS',
  (SELECT count(*) FROM app_user
    WHERE id = '10000000-0000-0000-0000-000000000009') = 0);

DO $$
DECLARE
  new_grant uuid;
  n bigint;
BEGIN
  INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000010',
          (SELECT id FROM role WHERE name = 'learner'),
          'run', 'a1000000-0000-0000-0000-000000000001', core_uid())
  RETURNING id INTO new_grant;

  SELECT count(*) INTO n FROM role_grant WHERE id = new_grant;
  PERFORM pg_temp.ok('course moderator can read back the learner grant they added',
    n = 1);

  UPDATE role_grant
     SET valid_to = greatest(now(), valid_from)
   WHERE id = new_grant;
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM pg_temp.ok('course moderator can end an in-scope Run grant', n = 1);
END $$;

SELECT pg_temp.refused('course moderator cannot claim another grantor even on an in-scope Run',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
     VALUES ('10000000-0000-0000-0000-000000000010',
             (SELECT id FROM role WHERE name = 'learner'),
             'run', 'a1000000-0000-0000-0000-000000000001',
             '10000000-0000-0000-0000-000000000010')$q$,
  '42501');

SELECT pg_temp.refused('course moderator cannot grant on another Course Run in the same Org',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
     VALUES ('10000000-0000-0000-0000-000000000010',
             (SELECT id FROM role WHERE name = 'learner'),
             'run', 'a1000000-0000-0000-0000-000000000003', core_uid())$q$,
  '42501');

DO $$
DECLARE
  n bigint;
BEGIN
  UPDATE role_grant
     SET valid_to = greatest(now(), valid_from)
   WHERE user_id = '10000000-0000-0000-0000-000000000009'
     AND role_id = (SELECT id FROM role WHERE name = 'learner')
     AND scope_type = 'run'
     AND scope_id = 'a1000000-0000-0000-0000-000000000003'
     AND valid_to IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM pg_temp.ok('course moderator cannot end an out-of-course Run grant', n = 0);
END $$;

-- The Org admin holds the same role permissions at Org A. The Course A1 and
-- Course A2 Runs are both in Org A; Run B1 is in Org B and stays hidden.
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000004', true);

SELECT pg_temp.ok('org admin sees Run grants across both Courses in their Org',
  (SELECT count(*) FROM role_grant
    WHERE scope_type = 'run'
      AND scope_id IN ('a1000000-0000-0000-0000-000000000001',
                       'a1000000-0000-0000-0000-000000000003')) >= 5);
SELECT pg_temp.ok('org admin cannot see Run grants in another Org',
  (SELECT count(*) FROM role_grant
    WHERE scope_type = 'run'
      AND scope_id = 'b1000000-0000-0000-0000-000000000001') = 0);
SELECT pg_temp.ok('org admin can read a Course-scoped grant in their Org',
  EXISTS (SELECT 1 FROM role_grant
           WHERE scope_type = 'course'
             AND scope_id = 'a1111111-1111-1111-1111-111111111111'
             AND user_id = '10000000-0000-0000-0000-000000000008'));

DO $$
DECLARE
  grant_a1 uuid;
  grant_a3 uuid;
  course_grant uuid;
  n bigint;
BEGIN
  INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000010',
          (SELECT id FROM role WHERE name = 'author'),
          'run', 'a1000000-0000-0000-0000-000000000001', core_uid())
  RETURNING id INTO grant_a1;
  INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000010',
          (SELECT id FROM role WHERE name = 'author'),
          'run', 'a1000000-0000-0000-0000-000000000003', core_uid())
  RETURNING id INTO grant_a3;

  PERFORM pg_temp.ok('org admin can read back grants on both in-Org Runs',
    (SELECT count(*) FROM role_grant WHERE id IN (grant_a1, grant_a3)) = 2);

  -- An Org permission also applies to a Course-scoped grant on a Course in
  -- that Org. The policy must pass the Course's org_id into role_has().
  INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000010',
          (SELECT id FROM role WHERE name = 'course_moderator'),
          'course', 'a2222222-2222-2222-2222-222222222222', core_uid())
  RETURNING id INTO course_grant;
  PERFORM pg_temp.ok('org admin can read back a Course grant in their Org',
    (SELECT count(*) FROM role_grant WHERE id = course_grant) = 1);

  UPDATE role_grant
     SET valid_to = greatest(now(), valid_from)
   WHERE id = course_grant;
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM pg_temp.ok('org permission can end a Course-scoped grant in that Org',
    n = 1);
END $$;

SELECT pg_temp.refused('org admin cannot grant on a Run in another Org',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
     VALUES ('10000000-0000-0000-0000-000000000010',
             (SELECT id FROM role WHERE name = 'author'),
             'run', 'b1000000-0000-0000-0000-000000000001', core_uid())$q$,
  '42501');

-- Preserve the platform-wide role.update override: this admin does not have
-- role.grant:course_moderator, but may still end a grant at any scope.
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000007', true);
DO $$
DECLARE
  n bigint;
BEGIN
  UPDATE role_grant
     SET valid_to = greatest(now(), valid_from)
   WHERE user_id = '10000000-0000-0000-0000-000000000008'
     AND role_id = (SELECT id FROM role WHERE name = 'course_moderator')
     AND scope_type = 'course'
     AND scope_id = 'a1111111-1111-1111-1111-111111111111'
     AND valid_to IS NULL;
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM pg_temp.ok('platform role.update still overrides scoped role-grant permission', n = 1);
END $$;

-- A learner can read their own Run grant, but role.read is not part of their
-- permissions, so no other grant on that Run is visible to them.
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000001', true);
SELECT pg_temp.ok('learner sees only their own role grant',
  (SELECT count(*) FROM role_grant) = 1
  AND (SELECT bool_and(user_id = '10000000-0000-0000-0000-000000000001')
         FROM role_grant));

SELECT pg_temp.refused('learner cannot grant a role to another User',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
     VALUES ('10000000-0000-0000-0000-000000000010',
             (SELECT id FROM role WHERE name = 'learner'),
             'run', 'a1000000-0000-0000-0000-000000000001', core_uid())$q$,
  '42501');

ROLLBACK;
