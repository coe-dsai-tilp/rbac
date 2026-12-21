-- Trimmed copy of the Core schema, kept only so the RBAC tests run on their own.
-- Assembled from the up sections of coe-dsai-tilp/commons src/migrations at
-- develop 8ee6ee8 (baseline, identity, roles, catalogue, learning, ops).
-- Column names, constraints and triggers match the real migrations. Tables not
-- touched by the RBAC layer are left out. Replace this file with Team 4's
-- schema when it lands here.


DO $$
BEGIN
  EXECUTE format('ALTER DATABASE %I SET timezone TO %L', current_database(), 'Asia/Kolkata');
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'commons_app') THEN
    CREATE ROLE commons_app NOLOGIN;
  END IF;
END $$;

GRANT USAGE ON SCHEMA public TO commons_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO commons_app;

CREATE FUNCTION set_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END $$;

CREATE FUNCTION forbid_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION '% is append-only', TG_TABLE_NAME USING ERRCODE = '23514';
END $$;



CREATE TABLE app_user (
  id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  oidc_subject           text NOT NULL UNIQUE,
  legal_name             text,
  date_of_birth          date,
  is_minor               boolean,
  apaar_abc_id           text,
  apaar_locks_at         timestamptz,
  identity_locked_at     timestamptz,
  onboarding_ends_at     timestamptz NOT NULL,
  onboarding_finished_at timestamptz,
  email                  text,
  status                 text NOT NULL DEFAULT 'active'
    CHECK (status IN ('active', 'suspended', 'erasure_pending', 'erased')),
  meta                   jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(meta) = 'object'),
  created_at             timestamptz NOT NULL DEFAULT now(),
  updated_at             timestamptz NOT NULL DEFAULT now(),
  -- Erasure keeps the row and oidc_subject, and scrubs the personal fields.
  CONSTRAINT app_user_email_present CHECK (status = 'erased' OR email IS NOT NULL),
  CONSTRAINT app_user_erased_scrubbed CHECK (
    status <> 'erased' OR (
      legal_name IS NULL AND date_of_birth IS NULL AND is_minor IS NULL
      AND apaar_abc_id IS NULL AND email IS NULL AND meta = '{}'::jsonb
    )
  )
);

CREATE INDEX app_user_email_idx ON app_user (lower(email));
CREATE INDEX app_user_meta_idx ON app_user USING gin (meta);

-- is_minor is derived from date_of_birth on every write. A periodic job
-- refreshes it by updating the row.
CREATE FUNCTION app_user_derive_is_minor() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.is_minor := NEW.date_of_birth
    > ((now() AT TIME ZONE 'Asia/Kolkata')::date - interval '18 years')::date;
  RETURN NEW;
END $$;

-- The APAAR id has its own window, as long as onboarding_window, which starts
-- when the id is first set. The trigger owns apaar_locks_at.
CREATE FUNCTION app_user_apaar_lock() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  prior_id    text;
  prior_locks timestamptz;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    prior_id := OLD.apaar_abc_id;
    prior_locks := OLD.apaar_locks_at;
  END IF;

  IF NEW.status = 'erased' THEN
    NEW.apaar_locks_at := NULL;
    RETURN NEW;
  END IF;

  IF NEW.apaar_abc_id IS DISTINCT FROM prior_id
     AND prior_locks <= now()
     AND current_setting('commons.identity_override', true) IS DISTINCT FROM 'on' THEN
    RAISE EXCEPTION 'identity-locked' USING ERRCODE = '23514';
  END IF;

  NEW.apaar_locks_at := prior_locks;
  IF prior_locks IS NULL AND NEW.apaar_abc_id IS NOT NULL THEN
    NEW.apaar_locks_at := now() + coalesce(
      (SELECT (value #>> '{}')::interval FROM platform_setting WHERE key = 'onboarding_window'),
      interval 'P7D');
  END IF;
  RETURN NEW;
END $$;

-- Identity lock (decision 4). The audited admin correction path sets
-- commons.identity_override = 'on' with SET LOCAL in its transaction.
CREATE FUNCTION app_user_identity_lock() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  locked boolean;
BEGIN
  IF current_setting('commons.identity_override', true) = 'on'
     OR NEW.status = 'erased' THEN
    RETURN NEW;
  END IF;

  IF OLD.identity_locked_at IS NOT NULL
     AND NEW.identity_locked_at IS DISTINCT FROM OLD.identity_locked_at THEN
    RAISE EXCEPTION 'identity-locked' USING ERRCODE = '23514';
  END IF;

  locked := OLD.identity_locked_at IS NOT NULL OR now() >= OLD.onboarding_ends_at;

  IF locked AND NEW.onboarding_ends_at IS DISTINCT FROM OLD.onboarding_ends_at THEN
    RAISE EXCEPTION 'identity-locked' USING ERRCODE = '23514';
  END IF;

  -- A User who has not finished on-boarding may still fill empty fields.
  IF locked AND (
       (NEW.legal_name IS DISTINCT FROM OLD.legal_name
        AND (OLD.onboarding_finished_at IS NOT NULL OR OLD.legal_name IS NOT NULL))
       OR
       (NEW.date_of_birth IS DISTINCT FROM OLD.date_of_birth
        AND (OLD.onboarding_finished_at IS NOT NULL OR OLD.date_of_birth IS NOT NULL))
     ) THEN
    RAISE EXCEPTION 'identity-locked' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END $$;

-- Triggers run in name order: derive first, then check.
CREATE TRIGGER app_user_10_is_minor BEFORE INSERT OR UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_derive_is_minor();
CREATE TRIGGER app_user_20_identity_lock BEFORE UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_identity_lock();
CREATE TRIGGER app_user_25_apaar_lock BEFORE INSERT OR UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION app_user_apaar_lock();
CREATE TRIGGER app_user_30_updated_at BEFORE UPDATE ON app_user
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- The User row is never deleted.
CREATE TRIGGER app_user_no_delete BEFORE DELETE ON app_user
  FOR EACH ROW EXECUTE FUNCTION forbid_change();
REVOKE DELETE ON app_user FROM commons_app;

CREATE TABLE org (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name         text NOT NULL,
  kind         text NOT NULL CHECK (kind IN ('hei', 'partner', 'platform')),
  external_ref text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER org_updated_at BEFORE UPDATE ON org
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE user_org_verification (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      uuid NOT NULL REFERENCES app_user (id),
  org_id       uuid NOT NULL REFERENCES org (id),
  method       text NOT NULL DEFAULT 'oidc_email'
    CHECK (method IN ('oidc_email', 'digilocker', 'apaar', 'nad', 'manual')),
  status       text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'verified', 'rejected', 'revoked')),
  verified_at  timestamptz,
  evidence_ref text,
  notes_json   jsonb,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX user_org_verification_user_idx ON user_org_verification (user_id);
CREATE INDEX user_org_verification_org_idx ON user_org_verification (org_id);

CREATE TRIGGER user_org_verification_updated_at BEFORE UPDATE ON user_org_verification
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- Append-only ledger. The current state is the latest row per user and purpose.
CREATE TABLE consent (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id        uuid NOT NULL REFERENCES app_user (id),
  notice_version text NOT NULL,
  notice_sha256  text NOT NULL CHECK (notice_sha256 ~ '^[0-9a-f]{64}$'),
  purpose        text NOT NULL CHECK (purpose IN ('platform_use', 'marketing')),
  action         text NOT NULL CHECK (action IN ('grant', 'withdraw')),
  recorded_at    timestamptz NOT NULL DEFAULT now(),
  source         text NOT NULL CHECK (source IN ('web', 'app', 'api', 'guardian', 'import')),
  given_by       uuid REFERENCES app_user (id),
  created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX consent_latest_idx ON consent (user_id, purpose, recorded_at DESC);
CREATE INDEX consent_given_by_idx ON consent (given_by) WHERE given_by IS NOT NULL;

CREATE TRIGGER consent_append_only BEFORE UPDATE OR DELETE ON consent
  FOR EACH ROW EXECUTE FUNCTION forbid_change();
CREATE TRIGGER consent_no_truncate BEFORE TRUNCATE ON consent
  FOR EACH STATEMENT EXECUTE FUNCTION forbid_change();
REVOKE UPDATE, DELETE ON consent FROM commons_app;

-- Rows are deleted when the User is erased.
CREATE TABLE notice (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES app_user (id),
  kind       text NOT NULL CHECK (kind IN ('consent', 'run', 'account', 'incident')),
  text       text NOT NULL,
  read_at    timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX notice_user_idx ON notice (user_id, created_at DESC);
CREATE INDEX notice_unread_idx ON notice (user_id, created_at DESC) WHERE read_at IS NULL;



CREATE TABLE role (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text NOT NULL UNIQUE CHECK (name ~ '^[a-z][a-z0-9_]*$'),
  permissions jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(permissions) = 'array'),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER role_updated_at BEFORE UPDATE ON role
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- scope_id points to a Course, Run or Org according to scope_type, so it has no
-- foreign key. granted_by is null for system grants.
CREATE TABLE role_grant (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES app_user (id),
  role_id    uuid NOT NULL REFERENCES role (id),
  scope_type text NOT NULL CHECK (scope_type IN ('course', 'run', 'org', 'platform')),
  scope_id   uuid,
  granted_by uuid REFERENCES app_user (id),
  valid_from timestamptz NOT NULL DEFAULT now(),
  valid_to   timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT role_grant_scope CHECK ((scope_type = 'platform') = (scope_id IS NULL)),
  CONSTRAINT role_grant_validity CHECK (valid_to IS NULL OR valid_to >= valid_from)
);

CREATE INDEX role_grant_user_idx ON role_grant (user_id, scope_type, scope_id);
CREATE INDEX role_grant_scope_idx ON role_grant (scope_type, scope_id);
CREATE INDEX role_grant_role_idx ON role_grant (role_id);
CREATE INDEX role_grant_granted_by_idx ON role_grant (granted_by) WHERE granted_by IS NOT NULL;

CREATE TRIGGER role_grant_updated_at BEFORE UPDATE ON role_grant
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

-- A grant is never deleted. It ends with valid_to.
CREATE TRIGGER role_grant_no_delete BEFORE DELETE ON role_grant
  FOR EACH ROW EXECUTE FUNCTION forbid_change();
REVOKE DELETE ON role_grant FROM commons_app;



CREATE TABLE course (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id     uuid NOT NULL REFERENCES org (id),
  code       text NOT NULL UNIQUE CHECK (code ~ '^[0-9a-f]{3}$'),
  -- The reserved list is a platform setting, checked by the application.
  slug       text NOT NULL UNIQUE
             CHECK (slug ~ '^[a-z][a-z0-9]*(-[a-z0-9]+)*$' AND length(slug) BETWEEN 3 AND 40),
  title      text NOT NULL,
  summary    text NOT NULL DEFAULT '',
  meta       jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(meta) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  -- Target for run (course_id, org_id).
  UNIQUE (id, org_id)
);
CREATE INDEX course_org_id_idx ON course (org_id);
CREATE INDEX course_meta_idx ON course USING gin (meta);
CREATE TRIGGER course_set_updated_at BEFORE UPDATE ON course
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE run (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id         uuid NOT NULL,
  org_id            uuid NOT NULL REFERENCES org (id),
  code              text NOT NULL CHECK (code ~ '^[0-9a-f]{3}$'),
  name              text NOT NULL,
  starts_at         timestamptz,
  ends_at           timestamptz,
  enrol_opens_at    timestamptz,
  enrol_closes_at   timestamptz,
  capacity          integer CHECK (capacity > 0),
  certificate_rules jsonb,
  meta              jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(meta) = 'object'),
  revisions         jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(revisions) = 'array'),
  current_rev       integer,
  status            text NOT NULL DEFAULT 'draft'
                    CHECK (status IN ('draft', 'submitted', 'scheduled', 'enrolling',
                                      'running', 'closed', 'archived', 'suspended')),
  access_mode       text NOT NULL DEFAULT 'closed'
                    CHECK (access_mode IN ('open', 'preview', 'closed')),
  access_audience   text CHECK (access_audience IN ('all', 'run_auditor')),
  approved_by       uuid REFERENCES app_user (id),
  approved_at       timestamptz,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  -- A Run belongs to the Org of its Course.
  FOREIGN KEY (course_id, org_id) REFERENCES course (id, org_id),
  UNIQUE (course_id, code),
  CONSTRAINT run_audience_matches_mode
    CHECK ((access_mode = 'closed') = (access_audience IS NULL)),
  CONSTRAINT run_current_rev_exists
    CHECK (current_rev BETWEEN 1 AND jsonb_array_length(revisions)),
  CONSTRAINT run_ends_after_start CHECK (ends_at > starts_at),
  CONSTRAINT run_enrol_closes_after_opens CHECK (enrol_closes_at > enrol_opens_at),
  CONSTRAINT run_approval_complete CHECK ((approved_by IS NULL) = (approved_at IS NULL)),
  CONSTRAINT run_suspended_keeps_status
    CHECK (status <> 'suspended' OR meta ? 'suspended_from')
);
CREATE INDEX run_org_id_idx ON run (org_id);
CREATE INDEX run_status_idx ON run (status);
CREATE INDEX run_meta_idx ON run USING gin (meta);
CREATE TRIGGER run_set_updated_at BEFORE UPDATE ON run
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();



CREATE TABLE enrolment (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id     uuid NOT NULL REFERENCES app_user (id),
  run_id      uuid NOT NULL REFERENCES run (id),
  joined_rev  int CHECK (joined_rev >= 1),
  status      text NOT NULL DEFAULT 'enrolled'
              CHECK (status IN ('enrolled', 'completed', 'withdrawn', 'removed')),
  enrolled_at timestamptz NOT NULL DEFAULT now(),
  source      text NOT NULL CHECK (source IN ('self', 'hei', 'admin')),
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, run_id)
);
CREATE INDEX enrolment_run_id_idx ON enrolment (run_id);

-- Quizzes are out of scope. attempt is the intended shape, and the revision
-- integrity check reads it.
CREATE TABLE attempt (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrolment_id uuid NOT NULL REFERENCES enrolment (id),
  item_id      text NOT NULL,
  rev_no       int NOT NULL CHECK (rev_no >= 1),
  generated    jsonb,
  submitted_at timestamptz,
  answers      jsonb,
  score        numeric,
  graded_by    uuid REFERENCES app_user (id),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX attempt_enrolment_item_idx ON attempt (enrolment_id, item_id);

CREATE TABLE progress (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrolment_id  uuid NOT NULL REFERENCES enrolment (id),
  item_id       text NOT NULL,
  state         text NOT NULL DEFAULT 'not_started'
                CHECK (state IN ('not_started', 'in_progress', 'done')),
  last_position int CHECK (last_position >= 0),
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (enrolment_id, item_id)
);

CREATE TABLE certificate (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  enrolment_id uuid NOT NULL UNIQUE REFERENCES enrolment (id),
  issued_at    timestamptz NOT NULL DEFAULT now(),
  serial       text NOT NULL UNIQUE,
  signature    text NOT NULL,
  storage_key  text NOT NULL,
  status       text NOT NULL DEFAULT 'valid' CHECK (status IN ('valid', 'revoked')),
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TRIGGER enrolment_updated_at BEFORE UPDATE ON enrolment
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER attempt_updated_at BEFORE UPDATE ON attempt
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER progress_updated_at BEFORE UPDATE ON progress
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();
CREATE TRIGGER certificate_updated_at BEFORE UPDATE ON certificate
  FOR EACH ROW EXECUTE FUNCTION set_updated_at();


-- Revision integrity, copied from 20261211000500_revision_integrity.sql in
-- commons. Without these two guards the fixture accepts a progress or attempt
-- row whose item is not in the Run's latest revision, which real Core refuses;
-- the checks then pass here and fail on the real schema. Keep them in step with
-- that migration.

CREATE FUNCTION run_revisions_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  old_len int := jsonb_array_length(OLD.revisions);
  new_len int;
  entry   jsonb;
  missing text;
BEGIN
  IF jsonb_typeof(NEW.revisions) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'run.revisions must be an array' USING ERRCODE = '23514';
  END IF;
  new_len := jsonb_array_length(NEW.revisions);
  IF new_len < old_len OR EXISTS (
    SELECT 1 FROM generate_series(0, old_len - 1) AS i
    WHERE NEW.revisions -> i IS DISTINCT FROM OLD.revisions -> i
  ) THEN
    RAISE EXCEPTION 'run.revisions is append-only' USING ERRCODE = '23514';
  END IF;

  FOR i IN old_len .. new_len - 1 LOOP
    entry := NEW.revisions -> i;
    IF jsonb_typeof(entry -> 'item_ids') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'a revision needs an item_ids array' USING ERRCODE = '23514';
    END IF;
    SELECT string_agg(used.item_id, ',' ORDER BY used.item_id) INTO missing
    FROM (
      SELECT a.item_id FROM attempt a
        JOIN enrolment e ON e.id = a.enrolment_id WHERE e.run_id = NEW.id
      UNION
      SELECT p.item_id FROM progress p
        JOIN enrolment e ON e.id = p.enrolment_id WHERE e.run_id = NEW.id
    ) AS used
    WHERE NOT (entry -> 'item_ids') ? used.item_id;
    IF missing IS NOT NULL THEN
      RAISE EXCEPTION 'item ids in use' USING ERRCODE = '23514', DETAIL = missing;
    END IF;
  END LOOP;
  RETURN NEW;
END $$;

CREATE TRIGGER run_revisions_guard BEFORE UPDATE OF revisions ON run
  FOR EACH ROW EXECUTE FUNCTION run_revisions_guard();

CREATE FUNCTION item_use_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  revs jsonb;
BEGIN
  SELECT r.revisions INTO revs
  FROM run r JOIN enrolment e ON e.run_id = r.id
  WHERE e.id = NEW.enrolment_id
  FOR SHARE OF r;

  IF NOT coalesce((revs -> -1 -> 'item_ids') ? NEW.item_id, false) THEN
    RAISE EXCEPTION 'item id not in the latest revision' USING ERRCODE = '23514';
  END IF;
  IF TG_TABLE_NAME = 'attempt' THEN
    IF NOT EXISTS (
      SELECT 1 FROM jsonb_array_elements(revs) AS x
      WHERE x -> 'rev_no' = to_jsonb(NEW.rev_no) AND (x -> 'item_ids') ? NEW.item_id
    ) THEN
      RAISE EXCEPTION 'item id not in revision rev_no' USING ERRCODE = '23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;

CREATE TRIGGER attempt_item_use BEFORE INSERT OR UPDATE OF enrolment_id, item_id, rev_no
  ON attempt FOR EACH ROW EXECUTE FUNCTION item_use_guard();
CREATE TRIGGER progress_item_use BEFORE INSERT ON progress
  FOR EACH ROW EXECUTE FUNCTION item_use_guard();
CREATE TRIGGER progress_item_move BEFORE UPDATE OF enrolment_id, item_id ON progress
  FOR EACH ROW
  WHEN (OLD.item_id IS DISTINCT FROM NEW.item_id
        OR OLD.enrolment_id IS DISTINCT FROM NEW.enrolment_id)
  EXECUTE FUNCTION item_use_guard();


-- platform_setting, from 20261211000400_ops.sql (identity triggers read it).
CREATE TABLE platform_setting (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  key        text NOT NULL UNIQUE,
  value      jsonb NOT NULL,
  updated_by uuid REFERENCES app_user (id),  -- null for seeded values
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
