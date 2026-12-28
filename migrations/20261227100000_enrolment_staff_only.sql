-- Every User gets run_auditor on the platform at sign-in, and it has
-- content.read. So content.read let everyone see all enrolments, and with them
-- change all progress and attempts. Staff are those with run.write.

-- migrate:up
SET LOCAL lock_timeout = '5s';

ALTER POLICY enrolment_select ON enrolment
  USING (user_id = core_uid() OR run_scope_has(core_uid(), 'run.write', run_id));

-- migrate:down
SET LOCAL lock_timeout = '5s';

ALTER POLICY enrolment_select ON enrolment
  USING (
    user_id = core_uid()
    OR run_scope_has(core_uid(), 'content.read', run_id)
    OR run_scope_has(core_uid(), 'run.write', run_id)
  );
