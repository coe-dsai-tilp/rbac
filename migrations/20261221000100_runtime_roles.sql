-- The limits on the two runtime database roles.
--
-- The roles are Core's: commons_app is created by Core's baseline and
-- commons_worker by its 20261223190000_access_check migration (coe-dsai-tilp/pgdb,
-- src/core/migrations). This file only takes away what neither may do, and a
-- rollback must leave them as Core made them.
--
-- Before this split, one role (commons_app) did everything: the API and the
-- workers both connected as it, with default privileges on every table. One
-- missed check, or one injected statement in the API, reached every row.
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

-- Nothing is re-granted here. Core never gave commons_app CREATE on the schema,
-- so the down must not give it back either: a rollback would leave the
-- application role able to create tables.
