-- One open grant per user, role and scope.
--
-- Without this, two open grants for the same role and scope can exist. Ending
-- one of them leaves the other in force, so a user who was "removed" keeps the
-- permission, and the audit trail shows a revoke that did nothing.
--
-- A grant is ended by setting valid_to, which frees the slot for a new grant.
-- The identity of a grant never changes after it is written, and an ended
-- grant is never reopened: both would rewrite history instead of appending to
-- it (docs/data-model.md, "Audit of grants").

-- migrate:up
SET LOCAL lock_timeout = '5s';

CREATE UNIQUE INDEX role_grant_open_uniq ON role_grant (
  user_id, role_id, scope_type, coalesce(scope_id, '00000000-0000-0000-0000-000000000000'::uuid)
) WHERE valid_to IS NULL;

CREATE FUNCTION role_grant_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.user_id    IS DISTINCT FROM OLD.user_id
     OR NEW.role_id    IS DISTINCT FROM OLD.role_id
     OR NEW.scope_type IS DISTINCT FROM OLD.scope_type
     OR NEW.scope_id   IS DISTINCT FROM OLD.scope_id
     OR NEW.granted_by IS DISTINCT FROM OLD.granted_by
     OR NEW.valid_from IS DISTINCT FROM OLD.valid_from THEN
    RAISE EXCEPTION 'role-grant-immutable' USING ERRCODE = '23514';
  END IF;

  IF OLD.valid_to IS NOT NULL AND NEW.valid_to IS NULL THEN
    RAISE EXCEPTION 'role-grant-reopen' USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END $$;

CREATE TRIGGER role_grant_10_append_only BEFORE UPDATE ON role_grant
  FOR EACH ROW EXECUTE FUNCTION role_grant_append_only();

-- migrate:down
SET LOCAL lock_timeout = '5s';

DROP TRIGGER role_grant_10_append_only ON role_grant;
DROP FUNCTION role_grant_append_only();
DROP INDEX role_grant_open_uniq;
