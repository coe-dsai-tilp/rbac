-- An ended grant could be brought back by moving valid_to to a later date. Only
-- clearing it was refused.

-- migrate:up
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION role_grant_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.user_id    IS DISTINCT FROM OLD.user_id
     OR NEW.role_id    IS DISTINCT FROM OLD.role_id
     OR NEW.scope_type IS DISTINCT FROM OLD.scope_type
     OR NEW.scope_id   IS DISTINCT FROM OLD.scope_id
     OR NEW.granted_by IS DISTINCT FROM OLD.granted_by
     OR NEW.valid_from IS DISTINCT FROM OLD.valid_from THEN
    RAISE EXCEPTION 'role-grant-immutable' USING ERRCODE = '23514';
  END IF;

  -- A grant ended before it started has valid_to = valid_from, both in the future.
  -- now() is when this transaction began, and another one may have ended the grant
  -- since then.
  IF (OLD.valid_to IS NOT NULL AND NEW.valid_to IS NULL)
     OR (OLD.valid_to <= greatest(now(), OLD.valid_from)
         AND NEW.valid_to IS DISTINCT FROM OLD.valid_to)
     OR (OLD.valid_to <= clock_timestamp() AND NEW.valid_to > OLD.valid_to) THEN
    RAISE EXCEPTION 'role-grant-reopen' USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END $$;

-- migrate:down
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION role_grant_append_only() RETURNS trigger LANGUAGE plpgsql AS $$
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
