#!/usr/bin/env bash
# Builds both APKs with the backend configuration baked in.
#
#   SUPABASE_URL="https://xxxx.supabase.co" \
#   SUPABASE_ANON_KEY="eyJ..." \
#   ENROLL_CODE="ABCD2345" \
#   scripts/build_apks.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${SUPABASE_URL:?set SUPABASE_URL}"
: "${SUPABASE_ANON_KEY:?set SUPABASE_ANON_KEY}"
: "${ENROLL_CODE:?set ENROLL_CODE}"

DEFINES=(
  --dart-define=SUPABASE_URL="$SUPABASE_URL"
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY"
  --dart-define=ENROLL_CODE="$ENROLL_CODE"
)

(cd "$ROOT/apps/admin_app" && flutter build apk --release "${DEFINES[@]}")
(cd "$ROOT/apps/device_app" && flutter build apk --release "${DEFINES[@]}")

mkdir -p "$ROOT/dist"
cp "$ROOT/apps/admin_app/build/app/outputs/flutter-apk/app-release.apk" "$ROOT/dist/Aegis-Admin.apk"
cp "$ROOT/apps/device_app/build/app/outputs/flutter-apk/app-release.apk" "$ROOT/dist/Aegis-Device.apk"
ls -lh "$ROOT/dist"
