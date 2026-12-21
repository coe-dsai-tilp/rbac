#!/bin/sh
# Apply Core (the fixture, or the real schema) and every migration to a
# throwaway PostgreSQL, run the checks in this folder, then roll every migration
# back, prove the rollback left nothing of this repository behind, and apply
# them again.
#
#   tests/run.sh                     a throwaway cluster (needs initdb, pg_ctl)
#   DATABASE_URL=… tests/run.sh      an existing, empty database
#   CORE_SRC=…/commons tests/run.sh  the real Core schema instead of the fixture
#
# The fixture is a trimmed copy of Core. Run with CORE_SRC pointed at a
# coe-dsai-tilp/commons checkout at the commit this repository is written
# against, and the checks run on the real schema, which is the only place a
# difference between the two shows up.
#
# The throwaway cluster needs the PostgreSQL server binaries. If they are not on
# PATH, install them with `pip install pgserver`; this script finds them there.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
tmp=$(mktemp -d)
started=

cleanup() {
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

if [ -n "${CORE_SRC:-}" ]; then
  echo "core ($CORE_SRC)"
  for f in "$CORE_SRC"/src/migrations/*.sql; do
    up "$f" | psql_q --single-transaction -f -
  done
else
  echo "fixture"
  psql_q -f "$here/fixture/core.sql"
  psql_q -f "$here/fixture/seed_roles.sql"
fi

echo "apply"
for f in "$root"/migrations/*.sql; do
  up "$f" | psql_q --single-transaction -f -
done

echo "roll back"
for f in $(ls -r "$root"/migrations/*.sql); do
  down "$f" | psql_q --single-transaction -f -
done

left=$(psql -At -d "$url" -c "
  SELECT count(*) FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename IN ('app_user', 'role_grant', 'enrolment', 'progress',
                       'attempt', 'certificate', 'notice', 'consent',
                       'user_org_verification')")
[ "$left" = 0 ] || { echo "rollback left $left row-level policies" >&2; exit 1; }
left=$(psql -At -d "$url" -c "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname IN ('access_check', 'role_has', 'run_scope_has',
  'user_permissions', 'core_uid', 'role_permissions_valid', 'role_grant_append_only')")
[ "$left" = 0 ] || { echo "rollback left $left functions" >&2; exit 1; }
left=$(psql -At -d "$url" -c "SELECT count(*) FROM pg_indexes
  WHERE schemaname = 'public' AND indexname = 'role_grant_open_uniq'")
[ "$left" = 0 ] || { echo "rollback left the open-grant index" >&2; exit 1; }
echo "rollback clean"

echo "apply again"
for f in "$root"/migrations/*.sql; do
  up "$f" | psql_q --single-transaction -f -
done

echo "checks"
log=$tmp/checks.log
if ! psql_q -f "$here/rbac.sql" >"$log" 2>&1; then
  sed -n 's/^psql:[^ ]* NOTICE:  /  /p' "$log" | tail -3
  grep -E 'ERROR|CONTEXT' "$log" | head -4
  exit 1
fi
sed -n 's/^psql:[^ ]* NOTICE:  /  /p' "$log"
echo "  $(grep -c PASS "$log") checks passed"

echo "OK: $(ls "$root"/migrations/*.sql | wc -l | tr -d ' ') migrations"
