-- Role permissions are read by permission name on every check, so the array
-- gets a GIN index, and every entry is held to the permission grammar.
--
-- A permission is `resource.action` (`content.read`), and a grant permission
-- names the role it may hand out (`role.grant:author`). Role names and the
-- full list are in docs/rbac.md.

-- migrate:up
SET LOCAL lock_timeout = '5s';

CREATE FUNCTION role_permissions_valid(p jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT jsonb_typeof(p) = 'array' AND NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements_text(p) AS e (permission)
     WHERE e.permission !~ '^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+(:[a-z][a-z0-9_]*)?$')
$$;

ALTER TABLE role ADD CONSTRAINT role_permissions_shape
  CHECK (role_permissions_valid(permissions));

CREATE INDEX role_permissions_gin ON role USING gin (permissions);

-- migrate:down
SET LOCAL lock_timeout = '5s';

DROP INDEX role_permissions_gin;
ALTER TABLE role DROP CONSTRAINT role_permissions_shape;
DROP FUNCTION role_permissions_valid(jsonb);
