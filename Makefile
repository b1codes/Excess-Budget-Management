# Excess Budget — backend developer commands.
# Usage: `make <target>` from the project root.

COMPOSE      ?= docker compose -f backend/docker-compose.yml
WEB          ?= web
DB           ?= db
FIRESTORE    ?= firestore
HEALTH_URL   ?= http://localhost:8000/api/v1/health

# Default target: show available commands.
.DEFAULT_GOAL := help

.PHONY: help
help:  ## Show this help.
	@awk 'BEGIN {FS = ":.*##"; printf "Targets:\n"} /^[a-zA-Z0-9_-]+:.*##/ {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}' $(MAKEFILE_LIST)

# --- Stack lifecycle ------------------------------------------------------

.PHONY: up
up:  ## Start the stack (db + web) detached. Builds if needed.
	$(COMPOSE) up -d --build
	@echo "→ http://localhost:8000/api/v1/health"

.PHONY: up-fg
up-fg:  ## Start the stack in the foreground (logs stream live).
	$(COMPOSE) up --build

.PHONY: down
down:  ## Stop and remove containers (preserves db volume).
	$(COMPOSE) down

.PHONY: restart
restart:  ## Restart the web service only.
	$(COMPOSE) restart $(WEB)

.PHONY: build
build:  ## Rebuild the web image without starting.
	$(COMPOSE) build $(WEB)

.PHONY: ps
ps:  ## Show container status.
	$(COMPOSE) ps

.PHONY: logs
logs:  ## Tail web logs (Ctrl-C to detach).
	$(COMPOSE) logs -f $(WEB)

.PHONY: logs-db
logs-db:  ## Tail Postgres logs.
	$(COMPOSE) logs -f $(DB)

.PHONY: logs-firestore
logs-firestore:  ## Tail Firestore emulator logs.
	$(COMPOSE) logs -f $(FIRESTORE)

# --- Django ---------------------------------------------------------------

.PHONY: migrate
migrate:  ## Apply migrations against the running stack.
	$(COMPOSE) exec $(WEB) uv run python manage.py migrate

.PHONY: makemigrations
makemigrations:  ## Generate new migrations (pass APP=<name> to scope).
	$(COMPOSE) exec $(WEB) uv run python manage.py makemigrations $(APP)

.PHONY: superuser
superuser:  ## Create a Django superuser interactively.
	$(COMPOSE) exec $(WEB) uv run python manage.py createsuperuser

.PHONY: shell
shell:  ## Open a Django shell inside the web container.
	$(COMPOSE) exec $(WEB) uv run python manage.py shell

.PHONY: bash
bash:  ## Open a bash shell inside the web container.
	$(COMPOSE) exec $(WEB) bash

# --- Database -------------------------------------------------------------

.PHONY: psql
psql:  ## Open a psql session against the dockerized Postgres.
	$(COMPOSE) exec $(DB) psql -U postgres -d excess

# --- Quality gates --------------------------------------------------------

.PHONY: test
test:  ## Run pytest inside the web container (pass ARGS=... for extras).
	$(COMPOSE) exec $(WEB) uv run pytest $(ARGS)

.PHONY: test-cov
test-cov:  ## Run pytest with coverage; fails below fail_under in pyproject.toml.
	$(COMPOSE) exec $(WEB) uv run pytest --cov --cov-report=term $(ARGS)

.PHONY: lint
lint:  ## Run ruff check (pass FIX=1 to auto-fix).
	$(COMPOSE) exec $(WEB) uv run ruff check $(if $(FIX),--fix,) .

.PHONY: format-check
format-check:  ## Check backend formatting with ruff (no changes written).
	$(COMPOSE) exec $(WEB) uv run ruff format --check .

# --- API contract ---------------------------------------------------------

.PHONY: openapi
openapi:  ## Regenerate backend/openapi.json (the API contract). No stack needed.
	cd backend && DJANGO_SECRET_KEY=$${DJANGO_SECRET_KEY:-openapi-export} uv run python manage.py export_openapi

.PHONY: openapi-check
openapi-check:  ## Fail if backend/openapi.json doesn't match the API.
	cd backend && DJANGO_SECRET_KEY=$${DJANGO_SECRET_KEY:-openapi-export} uv run python manage.py export_openapi --check

# --- Frontend & Widgetbook ------------------------------------------------
# Uses fvm (pinned by frontend/.fvmrc) when installed, so the Flutter version
# matches CI. Override with FLUTTER=... / DART=...

FVM          := $(shell command -v fvm 2>/dev/null)
FLUTTER      ?= $(if $(FVM),fvm flutter,flutter)
DART         ?= $(if $(FVM),fvm dart,dart)

.PHONY: fe-check
fe-check:  ## Frontend: dart format check + flutter analyze.
	cd frontend && $(DART) format --output=none --set-exit-if-changed lib test tool integration_test test_driver
	cd frontend && $(FLUTTER) analyze

.PHONY: fe-test
fe-test:  ## Frontend: run flutter tests (pass ARGS=... for extras).
	cd frontend && $(FLUTTER) test $(ARGS)

.PHONY: fe-test-cov
fe-test-cov:  ## Frontend: tests + coverage gate (MIN_COVERAGE=<n> to override).
	cd frontend && FLUTTER="$(FLUTTER)" DART="$(DART)" tool/coverage.sh $(ARGS)

.PHONY: bundle
bundle:  ## Frontend: release web build + download size budget.
	FLUTTER="$(FLUTTER)" DART="$(DART)" frontend/tool/bundle.sh

.PHONY: wb-check
wb-check:  ## Widgetbook: format check, analyze, and use-case smoke tests.
	cd frontend/widgetbook && $(DART) format --output=none --set-exit-if-changed lib test
	cd frontend/widgetbook && $(FLUTTER) analyze
	cd frontend/widgetbook && $(FLUTTER) test

.PHONY: goldens
goldens:  ## Widgetbook: compare every use case with its golden image (in Docker).
	frontend/tool/goldens.sh $(ARGS)

.PHONY: goldens-update
goldens-update:  ## Widgetbook: redraw the goldens that changed (in Docker).
	frontend/tool/goldens.sh --update-goldens $(ARGS)

.PHONY: e2e
e2e:  ## E2E journeys in Chrome against the full stack (needs Docker, Chrome, uv).
	FLUTTER="$(FLUTTER)" frontend/tool/e2e.sh $(ARGS)

.PHONY: monkey
monkey:  ## Random input on the app with a fake API (SEED=<n>, MONKEY_MINUTES=<n>).
	FLUTTER="$(FLUTTER)" frontend/tool/monkey.sh $(ARGS)

.PHONY: monkey-e2e
monkey-e2e:  ## The same in Chrome against the full stack (needs what e2e needs).
	E2E_TARGET=integration_test/monkey_test.dart FLUTTER="$(FLUTTER)" frontend/tool/e2e.sh $(ARGS)

# --- Infra ----------------------------------------------------------------

TERRAFORM    ?= terraform

.PHONY: tf-check
tf-check:  ## Terraform: fmt, validate, and tests with AWS mocked (no creds needed).
	cd infra && $(TERRAFORM) fmt -check -diff -recursive
	cd infra && $(TERRAFORM) init -backend=false -input=false >/dev/null
	cd infra && $(TERRAFORM) validate
	cd infra && $(TERRAFORM) test

.PHONY: iac-scan
iac-scan:  ## Lint the Dockerfile; scan it and the Terraform for misconfigurations.
	docker run --rm -i hadolint/hadolint:v2.17.0-alpine hadolint --failure-threshold info - < backend/Dockerfile
	for dir in infra backend; do \
	  docker run --rm -v "$(CURDIR):/src:ro" -w /src aquasec/trivy:0.77.0 config --quiet \
	    --skip-check-update --ignorefile infra/.trivyignore.yaml --exit-code 1 $$dir || exit 1; \
	done

.PHONY: container-smoke
container-smoke:  ## Build the production image and test it with the web build (SKIP_WEB=1: API only).
	FLUTTER="$(FLUTTER)" scripts/container-smoke.sh

.PHONY: smoke
smoke:  ## Smoke-test a deployment, read-only: make smoke API_URL=... WEB_URL=...
	python3 scripts/smoke.py $(if $(API_URL),--api-url "$(API_URL)") $(if $(WEB_URL),--web-url "$(WEB_URL)") $(ARGS)

.PHONY: smoke-test
smoke-test:  ## Test the smoke test: each check must fail when what it guards breaks.
	python3 -m unittest discover scripts/tests

.PHONY: load
load:  ## Load-test a throwaway production stack, about 90 s (DURATION=5m, RATE=<visits/s>).
	$(if $(DURATION),DURATION="$(DURATION)") $(if $(RATE),RATE="$(RATE)") backend/tool/load.sh

# --- Security -------------------------------------------------------------
# .github/workflows/security.yml runs these. The scanners run in Docker.

.PHONY: security
security: scan-deps scan-secrets check-deploy  ## Security: every quick scan (all but DAST).

.PHONY: scan-deps
scan-deps:  ## Security: known vulnerabilities in Python and Dart packages.
	docker run --rm -v "$(CURDIR):/src:ro" ghcr.io/google/osv-scanner:v2.8.1 \
	  scan source -L /src/backend/uv.lock -L /src/frontend/pubspec.lock

# Mounted at its own path too, so that linked worktrees can be scanned.
GIT_COMMON    = $(shell git rev-parse --path-format=absolute --git-common-dir)

.PHONY: scan-secrets
scan-secrets:  ## Security: secrets committed anywhere in the branch's history.
	docker run --rm -v "$(CURDIR):$(CURDIR):ro" -v "$(GIT_COMMON):$(GIT_COMMON):ro" \
	  -w "$(CURDIR)" ghcr.io/gitleaks/gitleaks:v8.30.1 \
	  git --no-banner --redact=100 --verbose --log-opts=HEAD "$(CURDIR)"

.PHONY: check-deploy
check-deploy:  ## Security: Django's deploy checks against example production settings.
	cd backend && env -i PATH="$$PATH" HOME="$$HOME" \
	  DJANGO_SECRET_KEY=$$(openssl rand -hex 48) JWT_SIGNING_KEY=$$(openssl rand -hex 48) \
	  DJANGO_DEBUG=false DJANGO_ALLOWED_HOSTS=api.example.com DJANGO_NUM_PROXIES=1 \
	  CORS_ALLOWED_ORIGINS=https://app.example.com \
	  EMAIL_BACKEND=django.core.mail.backends.smtp.EmailBackend \
	  PASSWORD_RESET_URL_TEMPLATE='https://app.example.com/#/reset?token={token}' \
	  uv run python manage.py check --deploy --fail-level WARNING

.PHONY: dast
dast:  ## Security: OWASP ZAP scan of a throwaway API (about 5 min, needs uv).
	backend/tool/dast.sh

# --- CI parity ------------------------------------------------------------

.PHONY: ci
ci: lint format-check openapi-check test-cov fe-check fe-test-cov bundle monkey wb-check goldens tf-check iac-scan smoke-test container-smoke security e2e  ## Run every CI check locally (needs `make up`).

.PHONY: health
health:  ## Hit the /health endpoint from the host.
	@curl -fsS $(HEALTH_URL) && echo

# --- Destructive ----------------------------------------------------------

.PHONY: clean
clean:  ## Stop containers AND delete the db volume. Wipes local data.
	@printf "This will DELETE the Postgres volume. Type 'yes' to continue: " \
	  && read confirm && [ "$$confirm" = "yes" ] \
	  && $(COMPOSE) down -v \
	  || echo "Aborted."
