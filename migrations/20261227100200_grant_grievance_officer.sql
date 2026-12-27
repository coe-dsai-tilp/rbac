-- No role had the permission to give someone grievance_officer, so the API refused
-- everyone. An org_admin gives it in their Org, a platform_admin on the platform.

-- migrate:up
SET LOCAL lock_timeout = '5s';

UPDATE role SET permissions = permissions || '["role.grant:grievance_officer"]'
 WHERE name IN ('org_admin', 'platform_admin')
   AND NOT permissions ? 'role.grant:grievance_officer';

-- migrate:down
SET LOCAL lock_timeout = '5s';

UPDATE role SET permissions = permissions - 'role.grant:grievance_officer'
 WHERE name IN ('org_admin', 'platform_admin');
