-- The permission check.
--
-- docs/api-internal.md: Core checks each permission with the stored function
-- `access_check(user, permission, scope_chain)` behind one public interface.
-- The forum and the API never read role names, only permissions on a resource.
--
-- Grants are read through SECURITY DEFINER functions owned by the schema owner.
-- That keeps the check working for callers who may not read role_grant, and it
-- keeps the row-level policies that call it from recursing.

-- migrate:up
SET LOCAL lock_timeout = '5s';

-- The caller's identity for this transaction. The API sets it with
-- set_config('commons.user_id', …, true) before it touches a policy table.
-- Unset means nobody: core_uid() is null and every check is false.
CREATE FUNCTION core_uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT nullif(current_setting('commons.user_id', true), '')::uuid
$$;

-- Does this user hold this permission at this Run, Course or Org, or at
-- platform scope? A grant covers its own scope only: platform grants cover
-- everything, an Org grant covers its Courses and Runs, a Course grant covers
-- its Runs. A suspended or erased user holds nothing.
CREATE FUNCTION role_has(p_user uuid, p_permission text, p_run uuid, p_course uuid, p_org uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1
      FROM role_grant g
      JOIN role r     ON r.id = g.role_id
      JOIN app_user u ON u.id = g.user_id
     WHERE g.user_id = p_user
       AND u.status = 'active'
       AND r.permissions ? p_permission
       AND g.valid_from <= now()
       AND (g.valid_to IS NULL OR g.valid_to > now())
       AND (g.scope_type = 'platform'
         OR (g.scope_type = 'run'    AND p_run    IS NOT NULL AND g.scope_id = p_run)
         OR (g.scope_type = 'course' AND p_course IS NOT NULL AND g.scope_id = p_course)
         OR (g.scope_type = 'org'    AND p_org    IS NOT NULL AND g.scope_id = p_org))
  )
$$;

-- The same question for a Run, with its Course and Org looked up. Policies on
-- rows that carry only a run_id use this.
CREATE FUNCTION run_scope_has(p_user uuid, p_permission text, p_run uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1
      FROM run r
      JOIN course c ON c.id = r.course_id
     WHERE r.id = p_run
       AND role_has(p_user, p_permission, r.id, c.id, r.org_id)
  )
$$;

-- access_check(user, permission, scope_chain), as documented. The chain is the
-- JSON array the API holds, most specific first:
--   [{"type":"run","id":"…"},{"type":"course","id":"…"},{"type":"org","id":"…"},{"type":"platform"}]
-- A missing level is simply absent from the chain.
CREATE FUNCTION access_check(p_user uuid, p_permission text, p_chain jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT role_has(
    p_user,
    p_permission,
    (SELECT (e ->> 'id')::uuid FROM jsonb_array_elements(p_chain) e WHERE e ->> 'type' = 'run'    LIMIT 1),
    (SELECT (e ->> 'id')::uuid FROM jsonb_array_elements(p_chain) e WHERE e ->> 'type' = 'course' LIMIT 1),
    (SELECT (e ->> 'id')::uuid FROM jsonb_array_elements(p_chain) e WHERE e ->> 'type' = 'org'    LIMIT 1)
  )
$$;

-- GET /users/me/permissions (docs/api-internal.md): every permission the user
-- holds, roles expanded, with the scope of the grant that carries it. A
-- suspended user gets no rows, which is the empty list that call documents.
CREATE FUNCTION user_permissions(p_user uuid, p_names text[] DEFAULT NULL)
RETURNS TABLE (permission text, scope_type text, scope_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT DISTINCT p.permission, g.scope_type, g.scope_id
    FROM role_grant g
    JOIN role r     ON r.id = g.role_id
    JOIN app_user u ON u.id = g.user_id
   CROSS JOIN LATERAL jsonb_array_elements_text(r.permissions) AS p (permission)
   WHERE g.user_id = p_user
     AND u.status = 'active'
     AND g.valid_from <= now()
     AND (g.valid_to IS NULL OR g.valid_to > now())
     AND (p_names IS NULL OR p.permission = ANY (p_names))
$$;

REVOKE ALL ON FUNCTION core_uid() FROM PUBLIC;
REVOKE ALL ON FUNCTION role_has(uuid, text, uuid, uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION run_scope_has(uuid, text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION access_check(uuid, text, jsonb) FROM PUBLIC;
REVOKE ALL ON FUNCTION user_permissions(uuid, text[]) FROM PUBLIC;

-- migrate:down
SET LOCAL lock_timeout = '5s';

DROP FUNCTION user_permissions(uuid, text[]);
DROP FUNCTION access_check(uuid, text, jsonb);
DROP FUNCTION run_scope_has(uuid, text, uuid);
DROP FUNCTION role_has(uuid, text, uuid, uuid, uuid);
DROP FUNCTION core_uid();
