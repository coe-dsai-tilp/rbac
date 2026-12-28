-- Checks for the RBAC layer. Every check prints PASS or raises and stops the
-- run. Run by tests/run.sh after Core and the migrations are applied.
--
-- The data below is deliberately small: two Orgs, three Courses, four Runs, and
-- one User per interesting position (learner, other learner, author, course
-- moderator, org admin, suspended learner, grievance officer, platform admin).

\set ON_ERROR_STOP on

CREATE FUNCTION pg_temp.ok(p_label text, p_cond boolean) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_cond IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL %', p_label;
  END IF;
  RAISE NOTICE 'PASS %', p_label;
END $$;

-- Runs p_stmt and expects it to be refused. With p_state, only that SQLSTATE
-- counts as the right refusal.
CREATE FUNCTION pg_temp.refused(p_label text, p_stmt text, p_state text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_stmt;
  EXCEPTION WHEN OTHERS THEN
    IF p_state IS NULL OR SQLSTATE = p_state THEN
      RAISE NOTICE 'PASS %', p_label;
      RETURN;
    END IF;
    RAISE EXCEPTION 'FAIL %: refused with % (%)', p_label, SQLSTATE, SQLERRM;
  END;
  RAISE EXCEPTION 'FAIL %: the statement was allowed', p_label;
END $$;

-- ---------------------------------------------------------------------------
-- data
-- ---------------------------------------------------------------------------

INSERT INTO org (id, name, kind) VALUES
  ('11111111-1111-1111-1111-111111111111', 'Org A', 'hei'),
  ('22222222-2222-2222-2222-222222222222', 'Org B', 'hei');

INSERT INTO course (id, org_id, code, slug, title) VALUES
  ('a1111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', 'a11', 'course-a', 'Course A'),
  ('a2222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', 'a22', 'course-a2', 'Course A2'),
  ('b1111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', 'b11', 'course-b', 'Course B');

-- Each Run carries one revision naming item-1, because Core only accepts a
-- progress row for an item in the Run's latest revision (pgdb
-- src/core/migrations/20261211000500_revision_integrity.sql). A Run with no
-- revision is not data Core would ever hold, so the checks must not build one.
INSERT INTO run (id, course_id, org_id, code, name, revisions, current_rev) VALUES
  ('a1000000-0000-0000-0000-000000000001', 'a1111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', '001', 'Run A1',
   '[{"rev_no": 1, "at": "2026-12-01T00:00:00+05:30", "note": "Initial revision", "item_ids": ["item-1"]}]'::jsonb, 1),
  ('a1000000-0000-0000-0000-000000000002', 'a1111111-1111-1111-1111-111111111111', '11111111-1111-1111-1111-111111111111', '002', 'Run A2',
   '[{"rev_no": 1, "at": "2026-12-01T00:00:00+05:30", "note": "Initial revision", "item_ids": ["item-1"]}]'::jsonb, 1),
  ('a1000000-0000-0000-0000-000000000003', 'a2222222-2222-2222-2222-222222222222', '11111111-1111-1111-1111-111111111111', '001', 'Run A3',
   '[{"rev_no": 1, "at": "2026-12-01T00:00:00+05:30", "note": "Initial revision", "item_ids": ["item-1"]}]'::jsonb, 1),
  ('b1000000-0000-0000-0000-000000000001', 'b1111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222', '001', 'Run B1',
   '[{"rev_no": 1, "at": "2026-12-01T00:00:00+05:30", "note": "Initial revision", "item_ids": ["item-1"]}]'::jsonb, 1);

INSERT INTO app_user (id, oidc_subject, email, legal_name, onboarding_ends_at) VALUES
  ('10000000-0000-0000-0000-000000000001', 'sub-learner',    'learner@example.org',    'Learner',    now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000002', 'sub-other',      'other@example.org',      'Other',      now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000003', 'sub-author',     'author@example.org',     'Author',     now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000004', 'sub-orgadmin',   'orgadmin@example.org',   'Org Admin',  now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000005', 'sub-suspended',  'suspended@example.org',  'Suspended',  now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000006', 'sub-officer',    'officer@example.org',    'Officer',    now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000007', 'sub-platform',   'platform@example.org',   'Platform',   now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000008', 'sub-coursemod',  'coursemod@example.org',  'Course Mod', now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000009', 'sub-throwaway',  'throwaway@example.org',  'Throwaway',  now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000010', 'sub-grant-target', 'grant-target@example.org', 'Grant Target', now() + interval '7 days');

UPDATE app_user SET status = 'suspended' WHERE id = '10000000-0000-0000-0000-000000000005';

INSERT INTO enrolment (id, user_id, run_id, source) VALUES
  ('e1000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'a1000000-0000-0000-0000-000000000001', 'self'),
  ('e1000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', 'a1000000-0000-0000-0000-000000000002', 'self'),
  ('e1000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000009', 'b1000000-0000-0000-0000-000000000001', 'self');

INSERT INTO role_grant (user_id, role_id, scope_type, scope_id) VALUES
  ('10000000-0000-0000-0000-000000000001', (SELECT id FROM role WHERE name = 'learner'),  'run',      'a1000000-0000-0000-0000-000000000001'),
  ('10000000-0000-0000-0000-000000000002', (SELECT id FROM role WHERE name = 'learner'),  'run',      'a1000000-0000-0000-0000-000000000002'),
  ('10000000-0000-0000-0000-000000000003', (SELECT id FROM role WHERE name = 'author'),   'course',   'a1111111-1111-1111-1111-111111111111'),
  ('10000000-0000-0000-0000-000000000004', (SELECT id FROM role WHERE name = 'org_admin'), 'org',     '11111111-1111-1111-1111-111111111111'),
  ('10000000-0000-0000-0000-000000000005', (SELECT id FROM role WHERE name = 'learner'),  'run',      'a1000000-0000-0000-0000-000000000001'),
  ('10000000-0000-0000-0000-000000000006', (SELECT id FROM role WHERE name = 'grievance_officer'), 'org', '11111111-1111-1111-1111-111111111111'),
  ('10000000-0000-0000-0000-000000000007', (SELECT id FROM role WHERE name = 'platform_admin'), 'platform', NULL),
  ('10000000-0000-0000-0000-000000000008', (SELECT id FROM role WHERE name = 'course_moderator'), 'course', 'a1111111-1111-1111-1111-111111111111'),
  ('10000000-0000-0000-0000-000000000009', (SELECT id FROM role WHERE name = 'learner'), 'run', 'a1000000-0000-0000-0000-000000000003'),
  ('10000000-0000-0000-0000-000000000009', (SELECT id FROM role WHERE name = 'learner'), 'run', 'b1000000-0000-0000-0000-000000000001');

-- An expired grant: the other learner held `learner` on Run A1 until yesterday.
INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, valid_from, valid_to) VALUES
  ('10000000-0000-0000-0000-000000000002', (SELECT id FROM role WHERE name = 'learner'), 'run', 'a1000000-0000-0000-0000-000000000001',
   now() - interval '30 days', now() - interval '1 day');

INSERT INTO notice (user_id, kind, text) VALUES
  ('10000000-0000-0000-0000-000000000001', 'account', 'Welcome'),
  ('10000000-0000-0000-0000-000000000002', 'account', 'Welcome');

INSERT INTO progress (enrolment_id, item_id, state) VALUES
  ('e1000000-0000-0000-0000-000000000001', 'item-1', 'done'),
  ('e1000000-0000-0000-0000-000000000002', 'item-1', 'done');

-- ---------------------------------------------------------------------------
-- the permission check
-- ---------------------------------------------------------------------------

SELECT pg_temp.ok('A1 a learner reads their own Run',
  role_has('10000000-0000-0000-0000-000000000001', 'content.read', 'a1000000-0000-0000-0000-000000000001', NULL, NULL));

SELECT pg_temp.ok('A2 a learner does not read another Run',
  NOT role_has('10000000-0000-0000-0000-000000000001', 'content.read', 'a1000000-0000-0000-0000-000000000002', NULL, NULL));

SELECT pg_temp.ok('A3 a Course-scoped author writes that Course''s Run',
  access_check('10000000-0000-0000-0000-000000000003', 'run.write',
    '[{"type":"run","id":"a1000000-0000-0000-0000-000000000001"},{"type":"course","id":"a1111111-1111-1111-1111-111111111111"},{"type":"org","id":"11111111-1111-1111-1111-111111111111"},{"type":"platform"}]'::jsonb));

SELECT pg_temp.ok('A4 the same author cannot write another Org''s Run',
  NOT access_check('10000000-0000-0000-0000-000000000003', 'run.write',
    '[{"type":"run","id":"b1000000-0000-0000-0000-000000000001"},{"type":"course","id":"b1111111-1111-1111-1111-111111111111"},{"type":"org","id":"22222222-2222-2222-2222-222222222222"},{"type":"platform"}]'::jsonb));

SELECT pg_temp.ok('A5 an Org grant covers a Run in that Org',
  run_scope_has('10000000-0000-0000-0000-000000000004', 'run.write', 'a1000000-0000-0000-0000-000000000001'));

SELECT pg_temp.ok('A6 an Org grant does not cover another Org',
  NOT run_scope_has('10000000-0000-0000-0000-000000000004', 'run.write', 'b1000000-0000-0000-0000-000000000001'));

SELECT pg_temp.ok('A7 an Org grant does not reach platform scope',
  NOT access_check('10000000-0000-0000-0000-000000000004', 'user.read', '[{"type":"platform"}]'::jsonb));

SELECT pg_temp.ok('A8 a platform grant reaches every scope',
  access_check('10000000-0000-0000-0000-000000000007', 'setting.update',
    '[{"type":"run","id":"b1000000-0000-0000-0000-000000000001"}]'::jsonb));

SELECT pg_temp.ok('A9 a suspended User holds nothing',
  NOT role_has('10000000-0000-0000-0000-000000000005', 'content.read', 'a1000000-0000-0000-0000-000000000001', NULL, NULL));

SELECT pg_temp.ok('A10 an expired grant does not count',
  NOT role_has('10000000-0000-0000-0000-000000000002', 'content.read', 'a1000000-0000-0000-0000-000000000001', NULL, NULL));

SELECT pg_temp.ok('A11 a holder may hand out the role it holds role.grant for',
  access_check('10000000-0000-0000-0000-000000000004', 'role.grant:author', '[{"type":"org","id":"11111111-1111-1111-1111-111111111111"}]'::jsonb));

SELECT pg_temp.ok('A12 and may not hand out one it does not',
  NOT access_check('10000000-0000-0000-0000-000000000004', 'role.grant:platform_admin', '[{"type":"org","id":"11111111-1111-1111-1111-111111111111"}]'::jsonb));

SELECT pg_temp.ok('A13 a grievance officer handles their Org',
  access_check('10000000-0000-0000-0000-000000000006', 'grievance.handle', '[{"type":"org","id":"11111111-1111-1111-1111-111111111111"}]'::jsonb));

SELECT pg_temp.ok('A14 and not another Org',
  NOT access_check('10000000-0000-0000-0000-000000000006', 'grievance.handle', '[{"type":"org","id":"22222222-2222-2222-2222-222222222222"}]'::jsonb));

SELECT pg_temp.ok('A15 no caller means no permission',
  NOT role_has(NULL, 'content.read', 'a1000000-0000-0000-0000-000000000001', NULL, NULL));

SELECT pg_temp.ok('A16 GET /users/me/permissions expands roles into permissions',
  (SELECT count(*) FROM user_permissions('10000000-0000-0000-0000-000000000001', ARRAY['content.read']) ) = 1);

SELECT pg_temp.ok('A17 a suspended User gets an empty permission list',
  (SELECT count(*) FROM user_permissions('10000000-0000-0000-0000-000000000005')) = 0);

SELECT pg_temp.ok('A18 grievance_officer is seeded with grievance.handle',
  EXISTS (SELECT 1 FROM role WHERE name = 'grievance_officer' AND permissions ? 'grievance.handle'));

SELECT pg_temp.ok('A19 the forum permissions reached the learner role',
  EXISTS (SELECT 1 FROM role WHERE name = 'learner' AND permissions ? 'post.read'));

SELECT pg_temp.ok('A20 every role''s permissions match the permission grammar',
  (SELECT count(*) FROM role WHERE NOT role_permissions_valid(permissions)) = 0);

-- ---------------------------------------------------------------------------
-- grants are append-only
-- ---------------------------------------------------------------------------

SELECT pg_temp.refused('G1 a second open grant for the same role and scope is refused',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, scope_id)
     VALUES ('10000000-0000-0000-0000-000000000001', (SELECT id FROM role WHERE name = 'learner'),
             'run', 'a1000000-0000-0000-0000-000000000001')$q$,
  '23505');

INSERT INTO role_grant (id, user_id, role_id, scope_type, scope_id)
  VALUES ('90000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000009',
          (SELECT id FROM role WHERE name = 'learner'), 'run', 'a1000000-0000-0000-0000-000000000001');

UPDATE role_grant SET valid_to = now() WHERE id = '90000000-0000-0000-0000-000000000001';

DO $$
BEGIN
  INSERT INTO role_grant (user_id, role_id, scope_type, scope_id)
  VALUES ('10000000-0000-0000-0000-000000000009', (SELECT id FROM role WHERE name = 'learner'),
          'run', 'a1000000-0000-0000-0000-000000000001');
  RAISE NOTICE 'PASS G2 ending a grant frees the slot for a new one';
EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'FAIL G2: %', SQLERRM;
END $$;

SELECT pg_temp.refused('G3 an ended grant cannot be reopened',
  $q$UPDATE role_grant SET valid_to = NULL WHERE id = '90000000-0000-0000-0000-000000000001'$q$,
  '23514');

SELECT pg_temp.refused('G4 a grant cannot be moved to another role',
  $q$UPDATE role_grant SET role_id = (SELECT id FROM role WHERE name = 'author')
      WHERE user_id = '10000000-0000-0000-0000-000000000009' AND valid_to IS NULL$q$,
  '23514');

-- ---------------------------------------------------------------------------
-- row-level security, as the application role
-- ---------------------------------------------------------------------------

BEGIN;
SET LOCAL ROLE commons_app;

SELECT pg_temp.ok('R1 with no caller set, the application role sees no enrolments',
  (SELECT count(*) FROM enrolment) = 0);

COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000001', true);

SELECT pg_temp.ok('R2 a learner sees their own enrolment only',
  (SELECT count(*) FROM enrolment) = 1
  AND (SELECT bool_and(user_id = '10000000-0000-0000-0000-000000000001') FROM enrolment));

SELECT pg_temp.ok('R3 a learner sees their own notice only',
  (SELECT count(*) FROM notice) = 1);

SELECT pg_temp.ok('R4 a learner sees their own progress only',
  (SELECT count(*) FROM progress) = 1);

SELECT pg_temp.ok('R5 a learner sees their own user row only',
  (SELECT count(*) FROM app_user) = 1);

SELECT pg_temp.ok('R6 a learner sees their own grants only',
  (SELECT count(*) FROM role_grant) = 1);

UPDATE enrolment SET status = 'withdrawn'
 WHERE user_id = '10000000-0000-0000-0000-000000000002';

SELECT pg_temp.ok('R7 a learner cannot end another User''s enrolment',
  (SELECT count(*) FROM enrolment WHERE user_id = '10000000-0000-0000-0000-000000000002') = 0);

SELECT pg_temp.refused('R8 a learner cannot enrol somebody else',
  $q$INSERT INTO enrolment (user_id, run_id, source)
     VALUES ('10000000-0000-0000-0000-000000000002', 'a1000000-0000-0000-0000-000000000001', 'self')$q$,
  '42501');

SELECT pg_temp.refused('R9 the application role cannot delete a grant',
  $q$DELETE FROM role_grant$q$, '42501');

SELECT pg_temp.refused('R10 the application role cannot write a notice',
  $q$INSERT INTO notice (user_id, kind, text)
     VALUES ('10000000-0000-0000-0000-000000000001', 'account', 'x')$q$, '42501');

SELECT pg_temp.refused('R11 the application role cannot create a table',
  $q$CREATE TABLE sneaky (id int)$q$, '42501');

COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000004', true);

SELECT pg_temp.ok('R12 an Org admin sees every enrolment in their Org',
  (SELECT count(*) FROM enrolment) = 2
  AND (SELECT bool_and(run_id <> 'b1000000-0000-0000-0000-000000000001') FROM enrolment));

SELECT pg_temp.ok('R13 and none from another Org',
  (SELECT count(*) FROM enrolment WHERE run_id = 'b1000000-0000-0000-0000-000000000001') = 0);

COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000005', true);

SELECT pg_temp.refused('R14 a suspended User cannot make themselves active again',
  $q$UPDATE app_user SET status = 'active' WHERE id = '10000000-0000-0000-0000-000000000005'$q$,
  '23514');

COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000007', true);

SELECT pg_temp.ok('R15 a platform admin with user.read sees every user',
  (SELECT count(*) FROM app_user) = 10);

COMMIT;

BEGIN;
SET LOCAL ROLE commons_worker;

SELECT pg_temp.ok('R16 the worker sees every enrolment',
  (SELECT count(*) FROM enrolment) = 3);

SELECT pg_temp.ok('R17 the worker sees every user',
  (SELECT count(*) FROM app_user) = 10);

COMMIT;

-- ---------------------------------------------------------------------------
-- a User with only the role that everyone gets at sign-in
-- ---------------------------------------------------------------------------

INSERT INTO app_user (id, oidc_subject, email, legal_name, onboarding_ends_at) VALUES
  ('10000000-0000-0000-0000-000000000011', 'sub-stranger',     'stranger@example.org',     'Stranger',      now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000012', 'sub-org-auditor',  'org-auditor@example.org',  'Org Auditor',   now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000013', 'sub-run-auditor',  'run-auditor@example.org',  'Run Auditor',   now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000014', 'sub-all-auditor',  'all-auditor@example.org',  'All Auditor',   now() + interval '7 days'),
  ('10000000-0000-0000-0000-000000000015', 'sub-crs-auditor',  'crs-auditor@example.org',  'Crs Auditor',   now() + interval '7 days');

INSERT INTO role_grant (user_id, role_id, scope_type, scope_id)
SELECT v.user_id::uuid, r.id, v.scope_type, v.scope_id::uuid
  FROM (VALUES
    ('10000000-0000-0000-0000-000000000002', 'run_auditor', 'platform', NULL),
    ('10000000-0000-0000-0000-000000000011', 'run_auditor', 'platform', NULL),
    ('10000000-0000-0000-0000-000000000012', 'log_auditor', 'org',      '11111111-1111-1111-1111-111111111111'),
    ('10000000-0000-0000-0000-000000000013', 'log_auditor', 'run',      'b1000000-0000-0000-0000-000000000001'),
    ('10000000-0000-0000-0000-000000000014', 'log_auditor', 'platform', NULL),
    ('10000000-0000-0000-0000-000000000015', 'log_auditor', 'course',   'b1111111-1111-1111-1111-111111111111')
  ) AS v (user_id, role, scope_type, scope_id)
  JOIN role r ON r.name = v.role;

INSERT INTO attempt (enrolment_id, item_id, rev_no, score)
  VALUES ('e1000000-0000-0000-0000-000000000001', 'item-1', 1, 90);
INSERT INTO certificate (enrolment_id, serial, signature, storage_key)
  VALUES ('e1000000-0000-0000-0000-000000000001', 'serial-1', 'signature', 'key');
INSERT INTO idempotency_key (user_id, key, request_sha256) VALUES
  ('10000000-0000-0000-0000-000000000001', '70000000-0000-0000-0000-000000000001', 'x'),
  ('10000000-0000-0000-0000-000000000011', '70000000-0000-0000-0000-000000000002', 'x');

-- One event in Org A, one in the Run of Org B, one of the platform.
DO $$ BEGIN PERFORM set_config('rbac.before', (SELECT count(*) FROM audit_event)::text, false); END $$;
INSERT INTO audit_event (actor_user_id, action, object_type, object_id, org_id, run_id) VALUES
  ('10000000-0000-0000-0000-000000000001', 'run.create', 'run', 'a1000000-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111', NULL),
  ('10000000-0000-0000-0000-000000000001', 'run.create', 'run', 'a1000000-0000-0000-0000-000000000001', '22222222-2222-2222-2222-222222222222', 'b1000000-0000-0000-0000-000000000001'),
  ('10000000-0000-0000-0000-000000000001', 'run.create', 'run', 'a1000000-0000-0000-0000-000000000001', NULL, NULL);

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000011', true);

SELECT pg_temp.ok('S1 everyone''s first role shows no enrolment, progress, attempt or certificate',
  (SELECT count(*) FROM enrolment) + (SELECT count(*) FROM progress)
  + (SELECT count(*) FROM attempt) + (SELECT count(*) FROM certificate) = 0);

UPDATE attempt SET score = 0;
UPDATE progress SET state = 'not_started';

SELECT pg_temp.refused('S2 and cannot add progress for somebody else',
  $q$INSERT INTO progress (enrolment_id, item_id, state)
     VALUES ('e1000000-0000-0000-0000-000000000003', 'item-1', 'done')$q$, '23514');

SELECT pg_temp.ok('S3 a User sees only their own saved answers',
  (SELECT count(*) FROM idempotency_key) = 1);
SELECT pg_temp.refused('S4 and cannot save one for somebody else',
  $q$INSERT INTO idempotency_key (user_id, key, request_sha256)
     VALUES ('10000000-0000-0000-0000-000000000001', '70000000-0000-0000-0000-000000000003', 'x')$q$, '42501');
DELETE FROM idempotency_key;

SELECT pg_temp.ok('S5 without audit.read nobody reads the audit log',
  (SELECT count(*) FROM audit_event) = 0);
INSERT INTO audit_event (actor_user_id, action, object_type, object_id)
  VALUES (core_uid(), 'run.create', 'run', 'a1000000-0000-0000-0000-000000000001');

COMMIT;

SELECT pg_temp.ok('S6 the changes of the stranger reached nobody',
  (SELECT score = 90 FROM attempt) AND (SELECT bool_and(state = 'done') FROM progress)
  AND (SELECT count(*) FROM idempotency_key) = 1);
SELECT pg_temp.ok('S7 but every request can write an audit event',
  (SELECT count(*) FROM audit_event) = current_setting('rbac.before')::int + 4);

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000002', true);
SELECT pg_temp.ok('S8 a learner with that role still sees only their own rows',
  (SELECT count(*) = 1 AND bool_and(user_id = core_uid()) FROM enrolment)
  AND (SELECT count(*) FROM progress) = 1 AND (SELECT count(*) FROM attempt) = 0
  AND (SELECT count(*) FROM certificate) = 0);
COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000008', true);
SELECT pg_temp.ok('S9 a course moderator still sees the learners of their Course',
  (SELECT count(*) FROM enrolment) = 2 AND (SELECT count(*) FROM progress) = 2);
COMMIT;

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000012', true);
SELECT pg_temp.ok('S10 an Org''s auditor reads that Org''s events only',
  (SELECT count(*) > 0 AND bool_and(org_id IS NOT DISTINCT FROM '11111111-1111-1111-1111-111111111111') FROM audit_event));
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000013', true);
SELECT pg_temp.ok('S11 a Run''s auditor reads that Run''s events only',
  (SELECT count(*) > 0 AND bool_and(run_id IS NOT DISTINCT FROM 'b1000000-0000-0000-0000-000000000001') FROM audit_event));
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000015', true);
SELECT pg_temp.ok('S12 a Course''s auditor reads the events of its Runs only',
  (SELECT count(*) > 0 AND bool_and(run_id IS NOT DISTINCT FROM 'b1000000-0000-0000-0000-000000000001') FROM audit_event));
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000014', true);
SELECT pg_temp.ok('S13 a platform auditor reads every event',
  (SELECT count(*) FROM audit_event) = current_setting('rbac.before')::int + 4);
COMMIT;

-- Two learners in the same Run, and the staff of their Course. Rolled back, so the
-- later checks keep their data.
BEGIN;
INSERT INTO enrolment (user_id, run_id, source) VALUES
  ('10000000-0000-0000-0000-000000000002', 'a1000000-0000-0000-0000-000000000001', 'self'),
  ('10000000-0000-0000-0000-000000000010', 'a1000000-0000-0000-0000-000000000003', 'self');
INSERT INTO role_grant (user_id, role_id, scope_type, scope_id)
  VALUES ('10000000-0000-0000-0000-000000000002', (SELECT id FROM role WHERE name = 'learner'),
          'run', 'a1000000-0000-0000-0000-000000000001');
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000002', true);
SELECT pg_temp.ok('S14 a learner does not see the others in the same Run',
  (SELECT count(*) = 2 AND bool_and(user_id = core_uid()) FROM enrolment)
  AND (SELECT count(*) FROM attempt) = 0);
DO $$
DECLARE
  n bigint;
BEGIN
  UPDATE progress SET state = 'in_progress';
  GET DIAGNOSTICS n = ROW_COUNT;
  PERFORM pg_temp.ok('S15 and changes only their own progress', n = 1);
END $$;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000003', true);
DO $$
DECLARE
  n bigint;
  m bigint;
BEGIN
  UPDATE progress SET state = 'done';
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE attempt SET score = 80;
  GET DIAGNOSTICS m = ROW_COUNT;
  PERFORM pg_temp.ok('S16 staff change progress and attempts in their Course, and see no other Course',
    n = 2 AND m = 1
    AND NOT EXISTS (SELECT 1 FROM enrolment WHERE run_id = 'a1000000-0000-0000-0000-000000000003'));
END $$;
SELECT set_config('commons.user_id', '', true);
INSERT INTO audit_event (action) VALUES ('audit.search');
SELECT pg_temp.ok('S17 an event without a caller is accepted', true);
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000002', true);
SELECT pg_temp.refused('S18 nobody writes an event in the name of somebody else',
  $q$INSERT INTO audit_event (action, actor_user_id)
     VALUES ('user.login', '10000000-0000-0000-0000-000000000001')$q$, '42501');
ROLLBACK;

-- ---------------------------------------------------------------------------
-- ended grants, and who appoints a grievance officer
-- ---------------------------------------------------------------------------

SELECT pg_temp.refused('G5 an ended grant cannot get a later end',
  $q$UPDATE role_grant SET valid_to = now() + interval '1 year' WHERE id = '90000000-0000-0000-0000-000000000001'$q$,
  '23514');

INSERT INTO role_grant (id, user_id, role_id, scope_type, scope_id, valid_from, valid_to)
  VALUES ('90000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000011',
          (SELECT id FROM role WHERE name = 'learner'), 'run', 'a1000000-0000-0000-0000-000000000001',
          now() + interval '1 day', now() + interval '2 days');
UPDATE role_grant SET valid_to = now() + interval '3 days' WHERE id = '90000000-0000-0000-0000-000000000002';
SELECT pg_temp.ok('G6 the end of a grant that has not ended can move',
  (SELECT valid_to > now() + interval '2 days'
     FROM role_grant WHERE id = '90000000-0000-0000-0000-000000000002'));
UPDATE role_grant SET valid_to = valid_from WHERE id = '90000000-0000-0000-0000-000000000002';
SELECT pg_temp.refused('G7 a grant ended before it started stays ended',
  $q$UPDATE role_grant SET valid_to = valid_from + interval '1 day' WHERE id = '90000000-0000-0000-0000-000000000002'$q$,
  '23514');

INSERT INTO role_grant (id, user_id, role_id, scope_type, scope_id, valid_to)
  VALUES ('90000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000011',
          (SELECT id FROM role WHERE name = 'learner'), 'run', 'a1000000-0000-0000-0000-000000000003',
          now() + interval '1 day');
-- The transaction began before the grant ended, so now() is still earlier.
BEGIN;
UPDATE role_grant SET valid_to = clock_timestamp() WHERE id = '90000000-0000-0000-0000-000000000003';
SELECT pg_temp.refused('G10 a grant that ended during the transaction stays ended',
  $q$UPDATE role_grant SET valid_to = now() + interval '1 year' WHERE id = '90000000-0000-0000-0000-000000000003'$q$,
  '23514');
ROLLBACK;

SELECT pg_temp.refused('G11 an end that is still to come cannot be removed',
  $q$UPDATE role_grant SET valid_to = NULL WHERE id = '90000000-0000-0000-0000-000000000003'$q$,
  '23514');

BEGIN;
SET LOCAL ROLE commons_app;
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000004', true);
INSERT INTO role_grant (user_id, role_id, scope_type, scope_id, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000008', (SELECT id FROM role WHERE name = 'grievance_officer'),
          'org', '11111111-1111-1111-1111-111111111111', core_uid());
SELECT pg_temp.refused('G8 an Org admin appoints a grievance officer in their Org, not on the platform',
  $q$INSERT INTO role_grant (user_id, role_id, scope_type, granted_by)
     VALUES ('10000000-0000-0000-0000-000000000008', (SELECT id FROM role WHERE name = 'grievance_officer'),
             'platform', core_uid())$q$, '42501');
SELECT set_config('commons.user_id', '10000000-0000-0000-0000-000000000007', true);
INSERT INTO role_grant (user_id, role_id, scope_type, granted_by)
  VALUES ('10000000-0000-0000-0000-000000000003', (SELECT id FROM role WHERE name = 'grievance_officer'),
          'platform', core_uid());
SELECT pg_temp.ok('G9 a platform admin appoints one on the platform',
  access_check(core_uid(), 'role.grant:grievance_officer', '[{"type":"platform"}]'::jsonb));
COMMIT;
