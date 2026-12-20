-- The two runtime database roles.
--
-- Before this, one role (commons_app) did everything: the API and the workers
-- both connected as it, with default privileges on every table. One missed
-- check, or one injected statement in the API, reached every row.
--
--   commons_app     the API. Subject to row-level security. Reads and writes
--                   the rows a request may touch: no DELETE, no DDL.
--   commons_worker  the jobs. Sees every row, but only through the tables its
--                   work needs. It cannot delete either.
--   commons_migrator the owner of the schema, and the only role that runs
--                   migrations. It is created outside a migration by an
--                   operator with superuser rights; see docs/db-roles.md.
--
-- The forum keeps its own pair (forum_app, forum_worker) for its own database.

-- migrate:up
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commons_worker') THEN
    CREATE ROLE commons_worker NOLOGIN;
  END IF;
END $$;

GRANT USAGE ON SCHEMA public TO commons_worker;

-- Neither runtime role may create anything.
REVOKE CREATE ON SCHEMA public FROM commons_app, commons_worker;

-- A statement that runs away is a bug, not a slow page. The limit is set on the
-- role, so it applies to every connection the service opens.
DO $$
BEGIN
  EXECUTE 'ALTER ROLE commons_app SET statement_timeout = ''15s''';
  EXECUTE 'ALTER ROLE commons_worker SET statement_timeout = ''120s''';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'statement_timeout not set: this role may not alter another role. Set it as the owner; see docs/db-roles.md';
END $$;

-- migrate:down
SET LOCAL lock_timeout = '5s';

DO $$
BEGIN
  EXECUTE 'ALTER ROLE commons_app RESET statement_timeout';
  EXECUTE 'ALTER ROLE commons_worker RESET statement_timeout';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'statement_timeout not reset: this role may not alter another role';
END $$;

GRANT CREATE ON SCHEMA public TO commons_app;
REVOKE USAGE ON SCHEMA public FROM commons_worker;
-- commons_worker is cluster-wide and may be shared, so it stays.
