#!/usr/bin/env bash
# Load test: runs the production image with Postgres and the Firestore emulator,
# and k6 against it (tool/load/load.js). Fails on errors and slow endpoints.
#
# Usage (from anywhere): backend/tool/load.sh
# Needs only Docker. Nothing here touches the dev stack, and no ports are opened.
# Results land in backend/build/load/.
#
# The Firestore emulator is a single in-memory process, not Firestore: use the
# results to compare one version of the code with another, not to predict
# production latency or capacity.
#
# Environment:
#   DURATION   how long to keep starting visits (default 60s)
#   RATE       visits a second, about 8 requests each (default 5)
#   LOAD_NAME  prefix of the container names (default excess-load)
set -euo pipefail

K6_IMAGE=grafana/k6:2.4.0
DURATION="${DURATION:-60s}"
RATE="${RATE:-5}"
NAME="${LOAD_NAME:-excess-load}"
PROJECT=excess-budget-load

[[ "$DURATION" =~ ^[1-9][0-9]*[sm]$ ]] || { echo "DURATION must be like 60s or 5m" >&2; exit 2; }
[[ "$RATE" =~ ^[1-9][0-9]*$ ]] || { echo "RATE must be a whole number" >&2; exit 2; }

backend="$(cd "$(dirname "$0")/.." && pwd)"
out="$backend/build/load"
rm -rf "$out"
mkdir -p "$out"
chmod 777 "$out" # k6 runs as its own user

log() { printf '\033[36m[load]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[load]\033[0m %s\n' "$*" >&2; exit 1; }

wait_for() {
  local seconds="$1" what="$2"
  shift 2
  for _ in $(seq 1 "$seconds"); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  die "$what did not become ready within ${seconds}s"
}
is_healthy() { [[ "$(docker inspect -f '{{.State.Health.Status}}' "$1")" == healthy ]]; }

remove_stack() {
  docker rm -f "$NAME-api" "$NAME-db" "$NAME-firestore" "$NAME-k6" "$NAME-migrate" >/dev/null 2>&1 || true
  docker network rm "$NAME" >/dev/null 2>&1 || true
}
cleanup() {
  docker logs "$NAME-api" >"$out/api.log" 2>&1 || true
  remove_stack
  docker rmi -f "$NAME-api" >/dev/null 2>&1 || true
}
trap cleanup EXIT
remove_stack

log "Building the production image"
docker build -q -t "$NAME-api" "$backend" >/dev/null

log "Starting Postgres, the Firestore emulator and the API"
docker network create "$NAME" >/dev/null
docker run -d --name "$NAME-db" --network "$NAME" \
  -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=excess postgres:16-alpine >/dev/null
docker run -d --name "$NAME-firestore" --network "$NAME" google/cloud-sdk:emulators \
  gcloud emulators firestore start --host-port=0.0.0.0:8080 --project="$PROJECT" >/dev/null
wait_for 60 Postgres docker exec "$NAME-db" pg_isready -h 127.0.0.1 -U postgres -d excess
wait_for 120 "The Firestore emulator" docker exec "$NAME-firestore" curl -fsS http://localhost:8080

api_env=(
  -e DJANGO_SECRET_KEY=load-test-not-a-real-secret-key-padding-padding-padding
  -e DJANGO_DEBUG=false
  -e DJANGO_SECURE_SSL=false # there is no TLS proxy in front of this one
  -e DJANGO_ALLOWED_HOSTS="$NAME-api"
  -e DATABASE_URL="postgres://postgres:postgres@$NAME-db:5432/excess"
  -e DATABASE_CONN_MAX_AGE=60
  -e FIRESTORE_EMULATOR_HOST="$NAME-firestore:8080"
  -e GOOGLE_CLOUD_PROJECT="$PROJECT"
  -e GEMINI_API_KEY= # never call Gemini
  -e JWT_ACCESS_LIFETIME_MINUTES=240
)
# All traffic comes from one address, so the limits would answer most of it.
for scope in LOGIN LOGIN_ACCOUNT SIGNUP REFRESH; do api_env+=(-e "THROTTLE_$scope=off"); done
docker run --rm --name "$NAME-migrate" --network "$NAME" "${api_env[@]}" "$NAME-api" \
  python manage.py migrate --no-input >"$out/migrate.log" 2>&1 ||
  { cat "$out/migrate.log" >&2; die "migrate failed"; }
docker run -d --name "$NAME-api" --network "$NAME" "${api_env[@]}" "$NAME-api" >/dev/null
wait_for 60 "The API" is_healthy "$NAME-api"

log "Creating users, then $RATE visits a second for $DURATION"
status=0
docker run --rm --name "$NAME-k6" --network "$NAME" \
  -v "$backend/tool/load:/scripts:ro" -v "$out:/out" \
  -e BASE_URL="http://$NAME-api:8000" -e DURATION="$DURATION" -e RATE="$RATE" \
  "$K6_IMAGE" run --quiet /scripts/load.js || status=$?

# Written by handleSummary; missing if k6 never got that far.
[[ -f "$out/problems.txt" ]] || die "k6 didn't finish (exit code $status)"
if [[ -s "$out/problems.txt" ]]; then
  sed 's/^/  /' "$out/problems.txt" >&2
  die "Failed. The API's log: $out/api.log"
fi
[[ "$status" == 0 ]] || die "k6 failed (exit code $status)"
log "Passed."
