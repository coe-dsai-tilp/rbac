-- The roles and permissions the forum service needs (docs/data-model.md,
-- "Role"; docs/forum/README.md, "What the forum needs from Core").
--
-- Roles are data: this migration adds a role and adds permissions to existing
-- roles. It never resets a role's list, so a role an operator has changed
-- through the API keeps its changes.

-- migrate:up
SET LOCAL lock_timeout = '5s';

INSERT INTO role (name, permissions) VALUES
  ('grievance_officer', '["grievance.handle"]')
ON CONFLICT (name) DO NOTHING;

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN
    SELECT * FROM (VALUES
      ('learner',           '["post.read"]'::jsonb),
      ('author',            '["post.read", "note.create"]'::jsonb),
      -- course_moderator and org_admin hold everything author holds, so they
      -- take the same two (docs/data-model.md, "Roles").
      ('course_moderator',  '["post.read", "note.create"]'::jsonb),
      ('forum_moderator',   '["post.read", "post.create", "post.moderate", "report.handle", "infraction.record"]'::jsonb),
      ('org_admin',         '["post.read", "note.create"]'::jsonb),
      ('platform_admin',    '["note.create", "note.read", "infraction.record"]'::jsonb)
    ) AS v (name, permissions)
  LOOP
    UPDATE role
       SET permissions = (
         SELECT coalesce(jsonb_agg(DISTINCT p ORDER BY p), '[]'::jsonb)
           FROM jsonb_array_elements_text(role.permissions || r.permissions) AS t (p))
     WHERE name = r.name;
  END LOOP;
END $$;

-- migrate:down
SET LOCAL lock_timeout = '5s';

UPDATE role
   SET permissions = (
     SELECT coalesce(jsonb_agg(p ORDER BY p), '[]'::jsonb)
       FROM jsonb_array_elements_text(permissions) AS t (p)
      WHERE p NOT IN ('post.read', 'post.create', 'post.moderate', 'report.handle',
                      'infraction.record', 'note.create', 'note.read'));

-- Leave the role alone if a grant already names it: a rollback must not fail
-- on live data, and it must not take a grant's role out from under it.
DELETE FROM role r
 WHERE r.name = 'grievance_officer'
   AND NOT EXISTS (SELECT 1 FROM role_grant g WHERE g.role_id = r.id);
