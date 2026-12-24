#!/usr/bin/env bash
# Builds the production image and checks it as it would run in production:
# gunicorn with DEBUG off, Postgres, and the Firestore emulator with
# firestore.rules loaded. Then runs scripts/smoke.py, including its write
# journey, against that API and a release build of the web app. Everything is
# torn down on exit. CI and `make container-smoke` both use this script.
#
# Usage (from anywhere): scripts/container-smoke.sh
#
# Environment:
#   FLUTTER=...        toolchain (e.g. FLUTTER="fvm flutter")
#   SKIP_WEB=1         leave out the web app (no Flutter needed, much faster)
#   SMOKE_API_PORT, SMOKE_WEB_PORT   override the default ports
set -euo pipefail

read -r -a flutter <<<"${FLUTTER:-flutter}"
# Below 32768: Linux and macOS lend higher ports to outgoing connections, so
# binding one fails at random on a busy machine.
API_PORT="${SMOKE_API_PORT:-28210}"
WEB_PORT="${SMOKE_WEB_PORT:-28211}"
NAME=excess-infra-smoke
IMAGE="$NAME-api"
PROJECT=excess-budget-smoke
CANARY="canary-$(date +%s)-$RANDOM"

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"

log() { printf '\033[36m[smoke]\033[0m %s\n' "$*"; }
die() { printf '\033[31m[smoke]\033[0m %s\n' "$*" >&2; exit 1; }

web_pid=
remove_stack() {
  docker rm -f "$NAME-api" "$NAME-db" "$NAME-firestore" "$NAME-check" >/dev/null 2>&1 || true
  docker network rm "$NAME" >/dev/null 2>&1 || true
}
cleanup() {
  local status=$?
  if [[ $status -ne 0 ]] && docker inspect "$NAME-api" >/dev/null 2>&1; then
    log "Failed. Last lines from the API container:"
    docker logs --tail 40 "$NAME-api" >&2 || true
  fi
  [[ -n "$web_pid" ]] && kill "$web_pid" 2>/dev/null || true
  remove_stack
  docker rmi -f "$IMAGE" "$IMAGE-dev" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  return "$status"
}
trap cleanup EXIT
remove_stack

# Polls until "$@" succeeds, for up to $1 seconds.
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

# --- Build ----------------------------------------------------------------

# A copy of the build context, so files that must never reach the image can be
# planted in it without touching the real backend/.env.
context="$tmp/backend"
mkdir "$context"
(cd "$root/backend" && git ls-files -z --cached --others --exclude-standard |
  tar --null -T - -cf -) | tar -xf - -C "$context"

log "Building with a stale uv.lock (must fail)"
cp -R "$context" "$tmp/stale"
sed 's/^dependencies = \[/&"sqlparse",/' "$context/pyproject.toml" >"$tmp/stale/pyproject.toml"
if docker build --progress=plain --target builder "$tmp/stale" >"$tmp/stale.log" 2>&1; then
  die "The image builds although uv.lock doesn't match pyproject.toml"
fi
# Any other failure would hide that this check no longer works.
grep -q 'lockfile.*needs to be updated' "$tmp/stale.log" ||
  { cat "$tmp/stale.log" >&2; die "The build failed, but not because of uv.lock"; }

log "Building the development image"
docker build -q -t "$IMAGE-dev" --target dev "$context" >/dev/null
# As in docker-compose.yml, but offline: the dev tools must already be there.
docker run --rm --name "$NAME-check" --network none -v "$context:/app" "$IMAGE-dev" \
  uv run pytest --version >/dev/null || die "make test wouldn't work in the dev container"

log "Building the production image"
planted=(.env .env.production apps/.env db.sqlite3 private.pem)
for file in "${planted[@]}"; do echo "SECRET=$CANARY" >"$context/$file"; done
docker build -q -t "$IMAGE" "$context" >/dev/null

# --- The image ------------------------------------------------------------

log "Checking the image's contents"
docker create --name "$NAME-check" "$IMAGE" >/dev/null
docker export "$NAME-check" >"$tmp/image.tar"
docker rm "$NAME-check" >/dev/null
tar -tf "$tmp/image.tar" >"$tmp/files"
grep -qx 'app/manage.py' "$tmp/files" || die "The app isn't in the image"
if grep -aq "$CANARY" "$tmp/image.tar"; then
  die "A secret from the build context is in the image. Fix backend/.dockerignore."
fi
if grep -E '^app/(.*/)?(\.env[^/]*|tests/|conftest\.py)$|^opt/venv/bin/(pytest|ruff)$' "$tmp/files"; then
  die "The files above don't belong in the production image"
fi

in_image() { docker run --rm --name "$NAME-check" "$@"; }
[[ "$(in_image "$IMAGE" id -u)" != 0 ]] || die "The container runs as root"
if in_image "$IMAGE" touch /app/x 2>/dev/null; then die "The app can modify its own code"; fi

log "Starting without DJANGO_SECRET_KEY (must fail)"
docker run -d --name "$NAME-check" -e DJANGO_ALLOWED_HOSTS=api.example.com "$IMAGE" >/dev/null
for _ in $(seq 1 30); do
  [[ "$(docker inspect -f '{{.State.Running}}' "$NAME-check")" == true ]] || break
  sleep 1
done
[[ "$(docker inspect -f '{{.State.Running}} {{.State.ExitCode}}' "$NAME-check")" =~ ^false\ [1-9] ]] ||
  die "The API didn't exit with an error"
grep -q DJANGO_SECRET_KEY <<<"$(docker logs "$NAME-check" 2>&1)" ||
  die "The error doesn't name DJANGO_SECRET_KEY"
docker rm "$NAME-check" >/dev/null

log "Waiting for the health check to pass when localhost isn't an allowed host"
docker run -d --name "$NAME-check" -e DJANGO_SECRET_KEY="$(openssl rand -hex 32)" \
  -e DJANGO_ALLOWED_HOSTS=.example.com,api.example.org "$IMAGE" >/dev/null
wait_for 60 "The health check" is_healthy "$NAME-check"
docker rm -f "$NAME-check" >/dev/null

# --- The stack ------------------------------------------------------------

log "Starting Postgres and the Firestore emulator"
docker network create "$NAME" >/dev/null
docker run -d --name "$NAME-db" --network "$NAME" \
  -e POSTGRES_PASSWORD="$CANARY" -e POSTGRES_DB=excess postgres:16-alpine >/dev/null
docker run -d --name "$NAME-firestore" --network "$NAME" \
  -v "$root/backend/firestore.rules:/firestore.rules:ro" google/cloud-sdk:emulators \
  gcloud emulators firestore start --host-port=0.0.0.0:8080 --project="$PROJECT" \
  --rules=/firestore.rules >/dev/null

if [[ "${SKIP_WEB:-}" != 1 ]]; then
  log "Building the web app"
  # Budget categories build their icon from a stored code, which icon tree
  # shaking refuses to compile.
  (cd "$root/frontend" && "${flutter[@]}" build web --release --no-tree-shake-icons \
    --output="$tmp/web" \
    --dart-define=API_BASE_URL="http://localhost:$API_PORT/api/v1") >"$tmp/web.log" 2>&1 ||
    { cat "$tmp/web.log" >&2; die "flutter build web failed"; }
fi

# Over TCP: during first-time setup Postgres only listens on its socket, and
# restarts once.
wait_for 60 Postgres docker exec "$NAME-db" pg_isready -h 127.0.0.1 -U postgres -d excess
wait_for 120 "The Firestore emulator" docker exec "$NAME-firestore" curl -fsS http://localhost:8080

api_env=(
  -e DJANGO_SECRET_KEY="$(openssl rand -hex 32)"
  -e JWT_SIGNING_KEY="$(openssl rand -hex 32)"
  -e DJANGO_DEBUG=false
  -e DJANGO_SECURE_SSL=false # there is no TLS proxy in front of this one
  -e DJANGO_ALLOWED_HOSTS=localhost
  -e DATABASE_URL="postgres://postgres:$CANARY@$NAME-db:5432/excess"
  -e FIRESTORE_EMULATOR_HOST="$NAME-firestore:8080"
  -e GOOGLE_CLOUD_PROJECT="$PROJECT"
  -e CORS_ALLOWED_ORIGINS="http://localhost:$WEB_PORT"
)
log "Applying migrations"
in_image --network "$NAME" "${api_env[@]}" "$IMAGE" python manage.py migrate --no-input >/dev/null
in_image --network "$NAME" "${api_env[@]}" "$IMAGE" python manage.py migrate --check >/dev/null ||
  die "Migrations are still pending"

log "Starting the API (:$API_PORT)"
docker run -d --name "$NAME-api" --network "$NAME" -p "127.0.0.1:$API_PORT:8000" \
  "${api_env[@]}" "$IMAGE" >/dev/null
wait_for 60 "The API's health check" is_healthy "$NAME-api"

smoke=(--api-url "http://localhost:$API_PORT/api/v1" --write-journey)
if [[ "${SKIP_WEB:-}" != 1 ]]; then
  python3 "$root/scripts/spa_server.py" "$tmp/web" "$WEB_PORT" &
  web_pid=$!
  wait_for 10 "The web server" curl -fsS "http://localhost:$WEB_PORT"
  smoke+=(--web-url "http://localhost:$WEB_PORT")
fi

log "Running scripts/smoke.py"
python3 "$root/scripts/smoke.py" "${smoke[@]}"

log "Stopping the API"
docker stop --timeout 20 "$NAME-api" >/dev/null
[[ "$(docker inspect -f '{{.State.ExitCode}}' "$NAME-api")" == 0 ]] ||
  die "The API didn't shut down cleanly on SIGTERM"
log "The production image works."
