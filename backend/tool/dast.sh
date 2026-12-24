#!/usr/bin/env bash
# DAST: runs OWASP ZAP's API scan against a throwaway copy of the API, signed in
# as a fresh user. ZAP reads the endpoints from openapi.json and attacks each one
# (injection, path traversal, error disclosure, missing headers and so on).
#
# Usage (from anywhere): backend/tool/dast.sh
# Needs Docker and uv. Nothing here touches the dev stack. The report lands in
# backend/build/dast/. Fails on ZAP "FAIL" findings (tool/zap-rules.tsv) and
# lists the rest as warnings.
#
# Environment: DAST_API_PORT, DAST_DB_PORT and DAST_FIRESTORE_PORT override the
# ports, and DAST_NAME the prefix of the container names.
set -euo pipefail

ZAP_IMAGE=ghcr.io/zaproxy/zaproxy:stable
# Below 32768, where the OS lends ports to outgoing connections (see e2e.sh).
API_PORT="${DAST_API_PORT:-28300}"
DB_PORT="${DAST_DB_PORT:-28301}"
FIRESTORE_PORT="${DAST_FIRESTORE_PORT:-28302}"
NAME="${DAST_NAME:-excess-dast}"
PROJECT=excess-budget-dast
HOST=host.docker.internal # the machine running this script, seen from ZAP's container

backend="$(cd "$(dirname "$0")/.." && pwd)"
out="$backend/build/dast"
rm -rf "$out"
mkdir -p "$out"
chmod 777 "$out" # ZAP runs as its own user

log() { printf '\033[36m[dast]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[dast]\033[0m %s\n' "$*" >&2; exit 1; }

wait_for() {
  local seconds="$1" what="$2"
  shift 2
  for _ in $(seq 1 "$seconds"); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  die "$what did not become ready within ${seconds}s"
}

api_pid=""
cleanup() {
  [[ -n "$api_pid" ]] && kill "$api_pid" 2>/dev/null || true
  docker rm -f "$NAME-db" "$NAME-firestore" "$NAME-zap" >/dev/null 2>&1 || true
}
trap cleanup EXIT

log "Starting Postgres and the Firestore emulator"
docker run -d --rm --name "$NAME-db" -p "127.0.0.1:$DB_PORT:5432" \
  -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=excess postgres:16-alpine >/dev/null
docker run -d --rm --name "$NAME-firestore" -p "127.0.0.1:$FIRESTORE_PORT:8080" \
  google/cloud-sdk:emulators \
  gcloud emulators firestore start --host-port=0.0.0.0:8080 --project="$PROJECT" >/dev/null
wait_for 60 Postgres docker exec "$NAME-db" pg_isready -h 127.0.0.1 -U postgres -d excess
wait_for 120 "Firestore emulator" curl -fsS "http://127.0.0.1:$FIRESTORE_PORT"

# As in production, except plain HTTP, and no rate limits: they would stop the
# scan within seconds, and have their own tests.
export DJANGO_SECRET_KEY="dast-$(date +%s)-not-a-real-secret-key-padding-padding"
export JWT_SIGNING_KEY="jwt-$DJANGO_SECRET_KEY"
export DJANGO_DEBUG=false DJANGO_SECURE_SSL=false DJANGO_NUM_PROXIES=0
export DJANGO_ALLOWED_HOSTS="127.0.0.1,$HOST"
export DATABASE_URL="postgres://postgres:postgres@127.0.0.1:$DB_PORT/excess"
export DATABASE_CONN_MAX_AGE=600 # a new one per request exhausts Docker's port proxy
export FIRESTORE_EMULATOR_HOST="127.0.0.1:$FIRESTORE_PORT" GOOGLE_CLOUD_PROJECT="$PROJECT"
export GEMINI_API_KEY="" # never call Gemini
export JWT_ACCESS_LIFETIME_MINUTES=240
for scope in LOGIN LOGIN_ACCOUNT SIGNUP REFRESH PASSWORD_RESET_REQUEST \
  PASSWORD_RESET_ACCOUNT PASSWORD_RESET_CONFIRM SUGGESTIONS; do
  export "THROTTLE_$scope=off"
done

# Docker Desktop forwards to the loopback interface. On Linux the container
# arrives through the Docker bridge instead.
bind=0.0.0.0
[[ "$(uname)" == Darwin ]] && bind=127.0.0.1

log "Starting the API (:$API_PORT)"
cd "$backend"
uv sync --frozen --quiet
uv run python manage.py migrate --no-input >"$out/migrate.log" 2>&1 ||
  { cat "$out/migrate.log" >&2; die "migrate failed"; }
uv run gunicorn config.wsgi:application --bind "$bind:$API_PORT" --workers 3 \
  --access-logfile "$out/access.log" --error-logfile "$out/error.log" >"$out/api.log" 2>&1 &
api_pid=$!
wait_for 60 "The API" curl -fsS "http://127.0.0.1:$API_PORT/api/v1/health"

log "Creating a user with one of everything"
token="$(uv run python tool/dast_target.py "http://127.0.0.1:$API_PORT" openapi.json "$out/openapi.json")"

log "Scanning (a few minutes)"
cp tool/zap-rules.tsv "$out/"
status=0
docker run --rm --name "$NAME-zap" --add-host="$HOST:host-gateway" -v "$out:/zap/wrk:rw" \
  -e ZAP_AUTH_HEADER_VALUE="Bearer $token" \
  "$ZAP_IMAGE" zap-api-scan.py -t openapi.json -f openapi -O "http://$HOST:$API_PORT" \
  -c zap-rules.tsv -r report.html -w report.md -J report.json -T 30 || status=$?

# Proof that the scan was signed in: without the header every answer is a 401.
# PATCH only succeeds on the user's own records, so this also shows real ids were used.
grep -qE '"PATCH /api/v1/[^"]*" 200' "$out/access.log" ||
  die "The scan never got past authentication. See $out/access.log"
if grep -E '" 500 ' "$out/access.log" | cut -d'"' -f2 | sort | uniq -c | sort -rn | head -20 | grep .; then
  log "The requests above got a 500. Tracebacks: $out/api.log"
fi

# zap-api-scan.py: 0 clean, 1 at least one FAIL, 2 warnings only, 3 it broke.
case "$status" in
  0) log "Clean." ;;
  2) log "Warnings only. See $out/report.md" ;;
  *) die "Failed ($status). See $out/report.md" ;;
esac
