#!/usr/bin/env bash
# Runs the Supabase migrations against a throwaway PostgreSQL database and
# executes the authorization / state-machine tests.
#
# Usage:
#   DATABASE_URL="postgresql://postgres@localhost:5432/aegis_test" scripts/run_sql_tests.sh
#
# On a real Supabase project use `supabase db reset` instead; this script is
# for plain PostgreSQL (CI) using supabase/tests/harness.sql as the auth/storage
# stand-in.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PSQL="${PSQL:-psql}"
: "${DATABASE_URL:?set DATABASE_URL to a disposable database}"

run() {
  "$PSQL" "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$1"
}

echo "==> harness (auth/storage stand-in)"
run "$ROOT/supabase/tests/harness.sql"

echo "==> migrations"
for migration in "$ROOT"/supabase/migrations/*.sql; do
  echo "    $(basename "$migration")"
  run "$migration"
done

echo "==> tests"
"$PSQL" "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -f "$ROOT/supabase/tests/rls_test.sql"

echo "==> all SQL tests passed"
