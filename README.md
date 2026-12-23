# Excess-Budget-Management

[![MIT License](https://img.shields.io/badge/License-MIT-green.svg)](https://choosealicense.com/licenses/mit/)
[![Flutter](https://img.shields.io/badge/Flutter-v3.11.0-blue.svg)](https://flutter.dev/)
[![Django](https://img.shields.io/badge/Django-5.x-092e20.svg)](https://www.djangoproject.com/)
[![Django Ninja](https://img.shields.io/badge/Django%20Ninja-1.6-12a594.svg)](https://django-ninja.dev/)

**Excess-Budget-Management** is a full-stack personal finance application designed to help users track their income, manage accounts, set budget categories, and achieve financial goals through intelligent, AI-driven allocation.

---

## 🚀 Key Features

### 🧠 Balanced Allocation Intelligence (Phase 2)
The core engine of the app uses the **Gemini API** to suggest how to distribute "excess" funds. It intelligently balances between **"Savings"** (long-term, responsible goals) and **"Purchases"** (immediate treats) based on your 30-day historical data to prevent financial burnout.

### 📊 Subgoal Tracking & Aggregation (Phase 3)
Break down large, categorical goals (e.g., "Vacation" or "Tech Upgrade") into specific, actionable line items (subgoals).
- **Automatic Rollups:** Parent goals automatically aggregate the `target_amount` and `current_amount` of all nested subgoals in the service layer.
- **Granular Progress:** Track individual items (like "Flights" or "New Keyboard") within a unified master progress bar.

### 🛡️ Secure & Private
Authentication is handled via JWT (access + refresh) issued by `django-ninja-jwt`. Per-resource ownership is enforced at the application layer through a `get_owned_or_404` helper — every authenticated endpoint resolves resources scoped to the current user.

### 📱 Modern, Responsive UI
A beautiful Material 3 interface built with Flutter, featuring:
- **Outfit Typography:** Clean, premium font scales from Google Fonts.
- **Feature-First Architecture:** Organized for scalability and maintainability.
- **BLoC State Management:** Predictable, reactive UI updates.

---

## 🛠️ Tech Stack

### Frontend
- **Framework:** [Flutter](https://flutter.dev/) (Dart)
- **State Management:** [flutter_bloc](https://pub.dev/packages/flutter_bloc)
- **Navigation:** [go_router](https://pub.dev/packages/go_router)
- **Theming:** Material 3 with [Google Fonts (Outfit)](https://fonts.google.com/specimen/Outfit)

### Backend (Django + Django Ninja)
- **Framework:** [Django 5.x](https://www.djangoproject.com/) with [Django Ninja](https://django-ninja.dev/) for typed, OpenAPI-documented endpoints.
- **Domain data:** [Cloud Firestore](https://firebase.google.com/docs/firestore) (accounts, income, budget, goals, expenses, allocations, suggestions), reached only through the API. Locally: the Firestore emulator.
- **Users & auth:** PostgreSQL 16 (Dockerized for local dev). It holds nothing else.
- **Auth:** JWT access + refresh via [`django-ninja-jwt`](https://pypi.org/project/django-ninja-jwt/).
- **AI:** Gemini API consumed server-side from `apps/suggestions` (key never leaves the backend).
- **Tooling:** `uv`, `pytest-django`, `factory-boy`, `ruff`.

### Infrastructure
- **Cloud Provider:** AWS
- **IaC:** [Terraform](https://www.terraform.io/)
- **Services:** S3 (Static Website Hosting), CloudFront (CDN)

---

## 📁 Project Structure

```text
/
├── frontend/               # Flutter application code
│   ├── lib/features/       # Feature-based organization (auth, accounts, budget, goals)
│   └── lib/core/           # Routing, ApiClient infrastructure, shared utilities
├── backend/                # Django project (NinjaAPI mounted at /api/v1)
│   ├── apps/               # users, accounts, income, budget, goals, expenses,
│   │                       #   allocations, suggestions, dashboard, common
│   ├── config/             # Django settings, urls, NinjaAPI, JWTAuth
│   ├── docker-compose.yml  # Postgres, Firestore emulator + web service for local dev
│   ├── firestore.*         # Firestore security rules and composite indexes
│   └── Dockerfile          # `dev` stage for compose, `prod` (default) to deploy
├── infra/                  # Terraform configuration for AWS (S3, CloudFront), with tests
├── scripts/                # Smoke tests: production image and post-deploy
└── docs/                   # Phase specifications and implementation plans
```

---

## 🚦 Getting Started

### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) (^3.11.0)
- [Docker](https://www.docker.com/) + Docker Compose (for the local Postgres + Firestore emulator + Django stack)
- [`uv`](https://docs.astral.sh/uv/) (for running Django commands outside Docker, if preferred)
- [Terraform](https://www.terraform.io/downloads) (for infrastructure deployment)

### 1. Backend Setup
```bash
cd backend
cp .env.example .env
# Set DJANGO_SECRET_KEY, JWT_SIGNING_KEY (random strings), and GEMINI_API_KEY in .env.
docker compose up -d --build           # Postgres, Firestore emulator, Django at http://localhost:8000
curl http://localhost:8000/api/v1/health
```

### 2. Frontend Setup
```bash
cd frontend
flutter pub get
flutter run -d chrome --web-port=3000 \
  --dart-define=API_BASE_URL=http://localhost:8000/api/v1
```

Password reset emails aren't sent in development. The API prints them, with the
link, to its log: `docker compose logs web`.

### 3. Infrastructure Setup
```bash
cd infra
terraform init
terraform plan
terraform apply
```

## Firestore (local dev)

Business data (`accounts`, `budget`, `income`, `goals`, `expenses`, `allocations`,
`suggestions`) is stored in Google Cloud Firestore. Locally this runs against the
Firestore Emulator, started automatically by `make up` alongside Postgres (which
still backs auth only). No GCP project or credentials are needed for local dev —
the emulator runs fully offline against the dummy project ID in `.env.example`.

Run `make logs-firestore` to tail the emulator's logs.

### Rules and indexes

`backend/firestore.rules` denies every direct client request, signed in or not.
The API uses the server SDK, which bypasses rules. `backend/firestore.indexes.json`
lists the composite indexes that the API's queries need. Nothing deploys either
file automatically. After changing one (and once for a new database):

```bash
cd backend && firebase deploy --only firestore --project <gcp-project-id>
```

Deploy new indexes, and wait until they finish building, before the code that
needs them: until then its queries fail.

## Deploying

There is no deploy pipeline. The pieces are:

- **API:** `docker build backend` builds the production image: gunicorn on port 8000,
  not root, configured only through the environment (`backend/.env.example`). Run
  `python manage.py migrate` in it before each new version starts.
- **Web app:** build it, then upload `frontend/build/web` to the bucket
  (`terraform output s3_bucket_name`) and invalidate the CloudFront distribution.
  Budget categories choose icons at runtime, so without `--no-tree-shake-icons`
  the build fails:

  ```bash
  flutter build web --release --no-tree-shake-icons \
    --dart-define=API_BASE_URL=https://api.example.com/api/v1
  ```
- **Afterwards:** run the post-deploy smoke test (see "Testing & CI").

## 🔒 Security settings

With `DJANGO_DEBUG` off, the backend redirects to HTTPS, sends HSTS, marks cookies
secure and doesn't serve `/admin/`. Before deploying, run
`python manage.py check --deploy --fail-level WARNING` with the real environment.

| Variable | Default | Meaning |
| --- | --- | --- |
| `DJANGO_NUM_PROXIES` | `0` | Reverse proxies of ours in front of the API. **Set it** when TLS ends at a load balancer, or every request redirects forever. It also decides which `X-Forwarded-For` entry rate limits believe. |
| `DJANGO_SECURE_SSL` | on unless `DEBUG` | HTTPS redirect, HSTS and secure cookies. `/api/v1/health` always answers over HTTP. |
| `DJANGO_HSTS_SECONDS`, `DJANGO_HSTS_INCLUDE_SUBDOMAINS` | a year, on | How long browsers insist on HTTPS, and whether for subdomains too. |
| `DJANGO_ADMIN_ENABLED` | same as `DEBUG` | Serve the Django admin. |
| `JWT_SIGNING_KEY` | `DJANGO_SECRET_KEY` | Set a separate one, 32 characters or more. |
| `THROTTLE_*` | see `backend/.env.example` | Rate limits, such as `20/m`, `20/15m` or `off`. |

A client over a limit gets a 429 with `Retry-After`, in the usual error envelope.
Attempts are counted in a database table shared by all workers, which `migrate` creates.

## 🧪 Testing & CI

GitHub Actions (`.github/workflows/ci.yml`) runs on every pull request, on pushes
to `main`, and on demand. Each area has its own job, and each one has a matching
`make` target so you can run the same check locally:

| CI job | What it checks | Run locally |
| --- | --- | --- |
| Backend · lint | `ruff check` + `ruff format --check`, OpenAPI snapshot is current | `make lint format-check openapi-check` |
| Backend · tests + coverage | pytest against the Firestore emulator, coverage gate | `make test-cov` (after `make up`) |
| Frontend | `dart format`, `flutter analyze`, tests, coverage gate, web bundle budget, one monkey round | `make fe-check fe-test-cov bundle monkey` |
| Widgetbook | generated catalog is current, format, analyze, use-case smoke and accessibility tests, golden images | `make wb-check goldens` |
| Infra | `terraform fmt -check`, `validate` and `test` with AWS mocked (no credentials) | `make tf-check` |
| Container | Dockerfile lint, misconfiguration scan (Dockerfile + Terraform), production image smoke test | `make iac-scan smoke-test container-smoke` |
| E2E | critical user journeys in Chrome against the full stack | `make e2e` (no `make up` needed) |

`make ci` runs all of them in sequence, along with the quick security scans.

**Security scans** (`.github/workflows/security.yml`):

| Job | What it checks | When | Run locally |
| --- | --- | --- | --- |
| Dependencies | Python and Dart lockfiles against [OSV](https://osv.dev) | PR, main, nightly | `make scan-deps` |
| Secrets | the whole git history, with gitleaks | PR, main, nightly | `make scan-secrets` |
| Settings | `manage.py check --deploy` with example production settings | PR, main, nightly | `make check-deploy` |
| DAST | OWASP ZAP attacks a throwaway API, signed in; fails on any 5xx | nightly, on demand | `make dast` |

Static analysis is ruff's `S` (bandit) rules, in the lint job. To accept a finding,
record it with its reason: `.gitleaksignore`, `backend/tool/zap-rules.tsv`,
an `osv-scanner.toml`, or `# noqa: S...`. Revoke a real secret rather than ignoring it.

**Coverage gates.** Both gates start just below the current baseline and only go up:

- Backend: `fail_under` in `[tool.coverage.report]` in `backend/pyproject.toml`
  (branch coverage over `apps/` and `config/`, excluding tests and migrations).
- Frontend: `MIN_COVERAGE` in `frontend/tool/coverage.sh` (line coverage over
  `lib/`, excluding generated `*.g.dart`). The script imports every library before
  measuring, so files without tests count as 0% instead of being skipped.

When a change raises coverage, raise the gate in the same PR.

**API contract.** `backend/openapi.json` is the OpenAPI schema the API serves,
committed so that API changes show up in review. After changing a schema or
route, run `make openapi` (no stack needed) and commit the diff. CI fails if
it's stale. Both sides are tested against it:

- Backend: `apps/common/tests/test_openapi_snapshot.py` (snapshot is current and
  every operation has a typed response) and `test_error_envelopes.py` (the error
  bodies, which the schema doesn't describe).
- Frontend: `frontend/test/contract/`. Every fixture in `api_fixtures.dart` must
  match its response schema exactly (no extra keys). Every model must parse both
  the fullest and the smallest payload its schema allows. Every repository call
  is run against `ContractServer`, which rejects undocumented paths, methods and
  query parameters, and request bodies that break their schema. Decimal fields
  must be sent as strings ("12.50"), not JSON numbers.

If a frontend contract test fails after an API change, update the client (and
any fixtures) to the new shape. Don't loosen the checker.

**Firestore indexes.** Production refuses a query whose composite index is missing;
the emulator doesn't. So `conftest.py` checks every query that any backend test makes
against `firestore.indexes.json` and raises production's error. If a test fails with
"The query requires an index", add the index it names. See
`apps/common/tests/firestore_indexes.py`.

**Performance.** The checks on pull requests count work instead of timing it, so
they give the same answer on every machine.

- **Query budgets** (in the backend tests): `test_query_budgets.py` runs every
  endpoint on a small and a larger account. It must cost exactly its budget in
  Firestore documents read and written, round trips and SQL queries. More usually
  means a read inside a loop; if it costs less now, lower the budget. A new endpoint
  needs an entry.
- **Large data** (in the frontend tests): `test/performance/` opens the data-heavy
  screens with 30 and 300 of everything. The larger account may not build more
  widgets or send more requests. Passing doesn't prove that frames are fast: for
  that, use `flutter run --profile` on a real device.
- **Bundle size** (`make bundle`): what a browser downloads before the first screen,
  compressed. Limits are in `frontend/tool/check_bundle.dart`.
- **Load test** (`make load`, about 90 seconds; needs only Docker): k6 plays people
  using the app against the production image, Postgres and the Firestore emulator.
  `.github/workflows/nightly-load.yml` runs it for 5 minutes each night, or on demand
  from Actions. Results and the API log land in `backend/build/load/`.

  ```bash
  make load DURATION=5m RATE=10   # visits a second, about 8 requests each
  ```

  It fails if 1% of all requests or 10% of one endpoint's fail, if the server falls
  behind, or if an endpoint's 95th percentile is over its limit: 250 ms for reads,
  400 ms for writes, 1500 ms for signing in. On a laptop the slowest were 42, 34 and
  125 ms; the rest is room for GitHub's slower runners. Other heavy work on the
  machine or in Docker can fail it, so run it on its own. The emulator isn't
  Firestore, so this catches regressions but doesn't predict production speed. Rate
  limits are off, and suggestions are left out because they call Gemini.

**Infrastructure and deployment.**

- `infra/tests/` checks the planned S3 + CloudFront stack: private bucket, readable
  only by this distribution, HTTPS, and deep links. It needs Terraform 1.7+.
- `make iac-scan` runs hadolint and Trivy. Findings we accept are listed in
  `infra/.trivyignore.yaml`, each with its reason.
- `make container-smoke` builds the production image and runs it with Postgres and the
  Firestore emulator. It checks that the image holds no secrets or dev tools, isn't
  root, and refuses to start without `DJANGO_SECRET_KEY`, then runs the smoke test
  below against it and a release web build.
- `scripts/smoke.py` checks a running deployment. It is read-only unless you pass
  `--write-journey`, which signs up a throwaway user that the API can't delete:

  ```bash
  make smoke API_URL=https://api.example.com/api/v1 WEB_URL=https://app.example.com
  ```

  The same check runs from GitHub: Actions > Post-deploy smoke > Run workflow.

**Frontend test helpers** live in `frontend/test/helpers/`:

- `api_fixtures.dart`: JSON shaped like the real API responses (checked against
  `backend/openapi.json`). Money is a string such as `"100.00"` and `user_id` is
  never sent. Build payloads from these rather than writing them by hand, so tests
  catch parsing bugs.
- `fake_api.dart`: `FakeApi`, a real `ApiClient` over a fake HTTP adapter. Queue
  responses with `enqueue`, or answer by path with `route`, then assert on the
  recorded `requests`.
- `stateful_api.dart` and `stateful_app.dart`: the whole app on an in-memory API
  that remembers changes, checks every request against `backend/openapi.json`, and
  can be slow, flaky or offline.
- `mocks.dart`: mocktail repository mocks and model builders for bloc tests.
- `widget_harness.dart`: `pumpHarness` (the app theme plus providers) and
  `MockBloc`s for the app-wide blocs.
- `app_fonts.dart`: `setUpAll(loadAppFonts)` renders text in the app's real
  fonts. Use it in any test where the size or look of text matters.
- `accessibility/`: measures contrast on rendered screens and finds small tap
  targets, missing labels and cut-off text. Problems waiting for a design
  decision are in `known_gaps.dart`, which may only shrink.

**Accessibility** is checked for every Widgetbook use case, so adding a widget to
the catalog covers it. See `frontend/widgetbook/README.md`.

**Visual regression.** CI draws every Widgetbook use case at phone and desktop size,
light and dark, and compares it with the PNG in `frontend/widgetbook/test/goldens/`.
A new use case is covered automatically, but needs its goldens committed.

```bash
make goldens                           # compare (needs Docker; slow the first time)
make goldens-update                    # redraw only what changed, delete what's unused
```

When the comparison fails:

1. Look at the `.expected`, `.actual` and `.diff` pictures: in
   `frontend/widgetbook/build/goldens/`, or the `goldens` artifact of the CI run.
   Changed pixels are magenta.
2. If you didn't mean to change that, fix the code. If you did, run
   `make goldens-update` and commit the PNGs in the same PR.
3. Reviewers: GitHub shows changed PNGs side by side in "Files changed". Check that
   each one is explained by the PR.

Always update through `make`, which draws in a Linux container: macOS draws text
differently, so plain `flutter test` skips the comparison there. Upgrading Flutter or
a package can change many goldens at once; do that in a PR of its own.

**Random input.** Every run has a seed, and logs what it did, so a failure can be
replayed. Pull requests use fixed seeds; `.github/workflows/nightly-fuzz.yml` runs
all three for longer with a new seed each night, and can be started by hand with a
seed of your choice.

```bash
make monkey SEED=123                   # taps, drags, typing, rotation and a bad network
                                       # on the whole app, with an in-memory API
make monkey MONKEY_MINUTES=10          # keep going with new seeds
make monkey-e2e ARGS="--dart-define=SEED=123 --dart-define=MONKEY_SECONDS=300"
                                       # in Chrome, against the real API
FUZZ_EXAMPLES=500 uv run pytest apps/common/tests/test_api_fuzz.py --hypothesis-seed=123
                                       # in backend/: requests made up from the
                                       # OpenAPI schema (Schemathesis)
```

A failing monkey session prints its last actions and the command to replay it, and
saves the full list in `frontend/build/monkey/` (Chrome: `frontend/build/e2e/`).
Fix what it found together with a small test that does just the steps that matter:
`frontend/test/edge_cases/` for the app, `test_fuzz_regressions.py` for the API.
The widget monkey uses the app's real fonts, and fails on overflowing layouts too.

**End-to-end journeys.** `frontend/integration_test/` drives the real web app in
Chrome against a production-like backend: Django under gunicorn with `DEBUG` off,
Postgres, and the Firestore emulator. Nothing is mocked. `make e2e` (the script is
`frontend/tool/e2e.sh`, which CI also runs) does the whole thing:

1. starts throwaway Postgres and Firestore emulator containers on their own ports,
   so a running dev stack and its data are left alone;
2. migrates and starts the API, with CORS limited to the test app's origin;
3. starts chromedriver and runs the journeys with `flutter drive`;
4. tears everything down, pass or fail.

It needs Docker, Chrome, uv and Flutter. The script finds chromedriver through
`CHROMEDRIVER`, then `$CHROMEWEBDRIVER` (set on GitHub runners), then your
`PATH`. Failing all of those, it downloads one that matches your Chrome into
`frontend/build/e2e/`, which needs Node.

```bash
make e2e                                          # every journey (about 3–4 min)
make e2e ARGS=--dart-define=E2E_ONLY=Goals        # one group: Auth, Accounts,
                                                  # Dashboard, Budget, Income,
                                                  # Goals, Settings
E2E_HEADED=1 make e2e                             # watch it in a real window
E2E_KEEP_STACK=1 make e2e                         # leave the API up afterwards
```

When a journey fails, the output lists the text on screen at that moment.
`frontend/build/e2e/` holds a screenshot of the failure, `backend.log` (gunicorn's
access and error log) and `flutter-drive.log`. CI uploads that folder as the
`e2e-results` artifact.

Writing a journey (`frontend/integration_test/journeys/`):

- Sign up a fresh user (`uniqueEmail`) in every journey, so no two journeys share
  data and nothing needs wiping. Seed data you aren't testing through
  `BackendProbe` (the API directly) to keep journeys short.
- Check the server as well as the screen. After a UI action, assert what the API
  stored with `eventually(...)` and `BackendProbe`.
- Wait with `tester.waitFor` and `waitForGone`, not `pumpAndSettle`: requests
  are real, and some screens poll.
- Use `E2eApp.launch(tester, size: kPhone)` to cover the compact layout.
- Register new groups in `integration_test/app_e2e_test.dart`. Flutter web
  compiles one target per run, so that file is the single entry point.

When a journey finds a bug, fix it with a regression test at the lowest layer that
catches it (unit, bloc, widget or contract), as well as the journey.

**Flutter version.** `frontend/.fvmrc` pins the Flutter SDK, and CI reads it. With
[fvm](https://fvm.app) installed, the `make` targets use it automatically; otherwise
they fall back to whatever `flutter` is on your `PATH`.

**By hand.** What automation can't check, such as real devices and screen readers, is
in [docs/manual-qa.md](docs/manual-qa.md).

---

## 🗺️ Roadmap

- [x] **Phase 1: Foundation** - Basic account management, goal setting, and income tracking.
- [ ] **Phase 2: Balanced Allocation Intelligence** - Implementation of the Gemini-powered suggestion engine with historical balance tracking.
- [ ] **Phase 3: Subgoal Tracking & Aggregation** - Introduction of nested subgoals and automatic database-level aggregation.

---

## 📜 License
Distributed under the **MIT License**. See `LICENSE` for more information.

---

*Built with ❤️ by Brandon Lamer-Connolly (2026)*
