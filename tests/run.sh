#!/bin/sh
# Apply Core and every migration of this repository to a throwaway PostgreSQL,
# run the checks in this folder, then roll every migration back, prove that the
# rollback left nothing of this repository behind and that Core's rights
# survived it, and apply them again.
#
#   tests/run.sh                     a throwaway cluster (needs initdb, pg_ctl)
#   DATABASE_URL=… tests/run.sh      an existing, empty database
#   CORE_SRC=…/pgdb tests/run.sh     another pgdb checkout (default: ../pgdb)
# DATABASE_URL mode creates a temporary non-superuser login for the scope checks.
# Override RBAC_SCOPE_TEST_DATABASE_URL only when the test connection must differ.
# RBAC_SCOPE_TEST_PASSWORD can set its password; otherwise the runner generates one.
#
# Core is coe-dsai-tilp/pgdb, src/core/migrations. It is applied first and whole:
# its versions are older than 20261221000100, so in one folder with these the
# row-level policies of 20261221000600_rls_core.sql would use the permission
# functions before 20261223190000_access_check.sql creates them.
#
# The throwaway cluster needs the PostgreSQL server binaries. If they are not on
# PATH, install them with `pip install pgserver`; this script finds them there.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
core=${CORE_SRC:-$root/../pgdb}
core_mig=$core/src/core/migrations
[ -d "$core_mig" ] || {
  echo "no Core at $core_mig: check out coe-dsai-tilp/pgdb beside this repository, or set CORE_SRC" >&2
  exit 1
}
tmp=$(mktemp -d)
started=
test_role=rbac_scope_app_test
test_role_created=
test_url=

cleanup() {
  if [ -n "$test_role_created" ]; then
    psql_q -c "REVOKE commons_app FROM $test_role" >/dev/null 2>&1 || true
    psql_q -c "DROP ROLE $test_role" >/dev/null 2>&1 || true
  fi
  [ -n "$started" ] && pg_ctl -D "$tmp/data" -m immediate stop >/dev/null 2>&1
  rm -rf "$tmp"
}
trap cleanup EXIT

if [ -n "${DATABASE_URL:-}" ]; then
  url=$DATABASE_URL
else
  if ! command -v initdb >/dev/null 2>&1; then
    pgbin=$(python3 -c "import pgserver, os; print(os.path.join(os.path.dirname(pgserver.__file__), 'pginstall', 'bin'))" 2>/dev/null || true)
    [ -n "${pgbin:-}" ] && [ -d "$pgbin" ] && PATH=$pgbin:$PATH && export PATH
  fi
  command -v initdb >/dev/null 2>&1 || {
    echo "no initdb: install PostgreSQL server binaries, or set DATABASE_URL" >&2
    exit 1
  }
  initdb -D "$tmp/data" -U postgres -A trust >/dev/null
  pg_ctl -D "$tmp/data" -l "$tmp/log" -o "-k $tmp -c listen_addresses=" -w start >/dev/null
  started=yes
  createdb -h "$tmp" -U postgres rbac
  url="postgresql://postgres@/rbac?host=$tmp"
fi

psql_q() { psql -q -v ON_ERROR_STOP=1 -d "$url" "$@"; }
up()   { awk '/^-- migrate:up/{f=1;next} /^-- migrate:down/{f=0} f' "$1"; }
down() { awk '/^-- migrate:down/{f=1;next} f' "$1"; }

if [ -n "${DATABASE_URL:-}" ]; then
  test_url=${RBAC_SCOPE_TEST_DATABASE_URL:-}
  test_password=${RBAC_SCOPE_TEST_PASSWORD:-}
  if [ -z "$test_url" ]; then
    if [ -z "$test_password" ]; then
      test_password=$(python3 -c 'import secrets; print(secrets.token_urlsafe(32))')
    fi
    test_url=$(TEST_ROLE="$test_role" TEST_PASSWORD="$test_password" python3 - <<'PY'
import os
import sys
from urllib.parse import parse_qsl, quote, urlencode, urlsplit, urlunsplit

url = os.environ["DATABASE_URL"]
parts = urlsplit(url)
if parts.scheme not in ("postgres", "postgresql"):
    sys.exit("DATABASE_URL must be a PostgreSQL URI when RBAC_SCOPE_TEST_DATABASE_URL is unset")
host = parts.netloc.rsplit("@", 1)[-1]
userinfo = quote(os.environ["TEST_ROLE"], safe="") + ":" + quote(os.environ["TEST_PASSWORD"], safe="")
query = [
    (key, value)
    for key, value in parse_qsl(parts.query, keep_blank_values=True)
    if key.lower() not in ("user", "password")
]
print(urlunsplit((parts.scheme, userinfo + "@" + host, parts.path, urlencode(query, quote_via=quote), parts.fragment)))
PY
)
  fi
else
  test_url="postgresql:///rbac?host=$tmp"
  test_password=${RBAC_SCOPE_TEST_PASSWORD:-}
fi

echo "core ($core_mig)"
for f in "$core_mig"/*.sql; do
  up "$f" | psql_q --single-transaction -f -
done

# What a migration here can change: policies, row-level security, functions and
# who may give a role.
state() {
  psql -At -d "$url" -c "
    SELECT tablename, policyname, cmd, roles, qual, with_check FROM pg_policies ORDER BY 1, 2" -c "
    SELECT relname FROM pg_class WHERE relrowsecurity ORDER BY 1" -c "
    SELECT proname, md5(prosrc) FROM pg_proc WHERE pronamespace = 'public'::regnamespace ORDER BY 1, 2" -c "
    SELECT r.name, p FROM role r, jsonb_array_elements_text(r.permissions) p WHERE p LIKE 'role.grant:%' ORDER BY 1, 2"
}

echo "apply"
for f in "$root"/migrations/*.sql; do
  state >"$tmp/$(basename "$f").before"
  up "$f" | psql_q --single-transaction -f -
done

echo "roll back"
for f in $(ls -r "$root"/migrations/*.sql); do
  down "$f" | psql_q --single-transaction -f -
  state >"$tmp/after"
  diff "$tmp/$(basename "$f").before" "$tmp/after" >&2 || {
    echo "the rollback of $(basename "$f") is not complete" >&2
    exit 1
  }
done

left=$(psql -At -d "$url" -c "
  SELECT count(*) FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename IN ('app_user', 'role_grant', 'enrolment', 'progress',
                       'attempt', 'certificate', 'notice', 'consent',
                       'user_org_verification', 'audit_event', 'idempotency_key')")
[ "$left" = 0 ] || { echo "rollback left $left row-level policies" >&2; exit 1; }
left=$(psql -At -d "$url" -c "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname IN ('role_permissions_valid', 'role_grant_append_only',
  'app_user_no_self_reactivation')")
[ "$left" = 0 ] || { echo "rollback left $left functions" >&2; exit 1; }
left=$(psql -At -d "$url" -c "SELECT count(*) FROM pg_indexes
  WHERE schemaname = 'public' AND indexname = 'role_grant_open_uniq'")
[ "$left" = 0 ] || { echo "rollback left the open-grant index" >&2; exit 1; }
echo "rollback clean"

# The permission functions, the role and their grants are Core's. A rollback of
# this repository must leave every one of them as Core made it: when this
# repository still granted them, rolling it back took the rights away and every
# permission check failed.
missing=$(psql -At -d "$url" -c "SELECT 5 - count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname IN ('core_uid', 'role_has', 'run_scope_has',
  'access_check', 'user_permissions')")
[ "$missing" = 0 ] || { echo "rollback took $missing of Core's permission functions" >&2; exit 1; }
nogrant=$(psql -At -d "$url" -c "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname IN ('core_uid', 'role_has', 'run_scope_has',
  'access_check', 'user_permissions')
    AND (NOT has_function_privilege('commons_app', p.oid, 'EXECUTE')
      OR NOT has_function_privilege('commons_worker', p.oid, 'EXECUTE'))")
[ "$nogrant" = 0 ] || { echo "rollback took EXECUTE on $nogrant of Core's permission functions" >&2; exit 1; }
usage=$(psql -At -d "$url" -c "SELECT has_schema_privilege('commons_worker', 'public', 'USAGE')")
[ "$usage" = t ] || { echo "rollback took commons_worker's USAGE on schema public" >&2; exit 1; }
echo "core rights intact"

echo "apply again"
for f in "$root"/migrations/*.sql; do
  up "$f" | psql_q --single-transaction -f -
done

echo "checks under the migration connection"
log=$tmp/checks.log
if ! psql_q -f "$here/rbac.sql" >"$log" 2>&1; then
  sed -n 's/^psql:[^ ]* NOTICE:  /  /p' "$log" | tail -3
  grep -E 'ERROR|CONTEXT' "$log" | head -4
  exit 1
fi
sed -n 's/^psql:[^ ]* NOTICE:  /  /p' "$log"
echo "  $(grep -c PASS "$log") checks passed"

exists=$(psql_q -At -c "SELECT count(*) FROM pg_roles WHERE rolname = '$test_role'")
[ "$exists" = 0 ] || { echo "role $test_role already exists; use a clean test database" >&2; exit 1; }
if [ -n "$test_password" ]; then
  psql_q -v test_role="$test_role" -v test_password="$test_password" <<'SQL'
CREATE ROLE :"test_role" LOGIN PASSWORD :'test_password' INHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS;
SQL
else
  psql_q -c "CREATE ROLE $test_role LOGIN INHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS"
fi
test_role_created=yes
psql_q -c "GRANT commons_app TO $test_role"

echo "role-grant scope checks as the real non-superuser login ($test_role)"
app_log=$tmp/role-grant-scope.log
if [ -n "${DATABASE_URL:-}" ]; then
  if ! psql -q -v ON_ERROR_STOP=1 -d "$test_url" -f "$here/role_grant_scope_app.sql" >"$app_log" 2>&1; then
    cat "$app_log"
    exit 1
  fi
else
  if ! psql -q -v ON_ERROR_STOP=1 -U "$test_role" -d "$test_url" -f "$here/role_grant_scope_app.sql" >"$app_log" 2>&1; then
    cat "$app_log"
    exit 1
  fi
fi
sed -n 's/^psql:[^ ]* NOTICE:  /  /p' "$app_log"
echo "  $(grep -c PASS "$app_log") checks passed"
echo "OK: $(ls "$root"/migrations/*.sql | wc -l | tr -d ' ') migrations on $(ls "$core_mig"/*.sql | wc -l | tr -d ' ') of Core"
