#!/usr/bin/env python3
"""Post-deploy smoke test: is this deployment up, wired together and locked down?

    scripts/smoke.py --api-url https://api.example.com/api/v1 \\
                     --web-url https://app.example.com

--api-url is the value the web app was built with (API_BASE_URL). Give either URL
or both; the CORS and "bundle calls this API" checks need both.

Read-only by default: it only sends GETs, CORS preflights, and one login for an
account that doesn't exist. --write-journey also signs up a throwaway user and
works through the main features. It deletes the budget data it creates, but the
API can't delete users, so the smoke-…@example.com user stays behind.

Standard library only, so it runs anywhere with Python 3.10+.
"""

import argparse
import base64
import hashlib
import hmac
import json
import re
import secrets
import sys
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import urlencode, urlsplit

OPENAPI = Path(__file__).resolve().parent.parent / "backend" / "openapi.json"
LOCAL_HOSTS = {"localhost", "127.0.0.1"}
NO_ID = "00000000-0000-0000-0000-000000000000"
# Placeholders from backend/.env.example. A deployment signing with one of these
# accepts tokens that anyone can forge.
PUBLISHED_KEYS = [
    "replace-me-with-another-long-random-string",
    "replace-me-with-a-long-random-string",
]


class CheckFailed(Exception):
    pass


def expect(condition, message):
    if not condition:
        raise CheckFailed(message)


@dataclass
class Response:
    status: int
    headers: object
    body: bytes

    @property
    def text(self) -> str:
        return self.body.decode("utf-8", "replace")

    def json(self):
        try:
            return json.loads(self.body)
        except ValueError:
            raise CheckFailed(f"expected JSON, got {self.text[:80]!r}") from None

    def header(self, name) -> str:
        return self.headers.get(name) or ""


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


_opener = urllib.request.build_opener(_NoRedirect)


def request(method, url, *, headers=None, data=None, token=None) -> Response:
    headers = dict(headers or {})
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if data is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(data).encode()
    req = urllib.request.Request(url, method=method, headers=headers, data=data)
    try:
        with _opener.open(req, timeout=20) as r:
            return Response(r.status, r.headers, r.read())
    except urllib.error.HTTPError as e:
        with e:
            return Response(e.code, e.headers, e.read())
    except OSError as e:
        raise CheckFailed(f"{method} {url}: {e}") from e


def forged_token(key: str | None) -> str:
    """An access token for a user that doesn't exist, unsigned if key is None."""

    def part(raw: bytes) -> str:
        return base64.urlsafe_b64encode(raw).rstrip(b"=").decode()

    header = {"alg": "none" if key is None else "HS256", "typ": "JWT"}
    now = int(time.time())
    claims = {
        "token_type": "access",
        "user_id": NO_ID,
        "jti": "smoke",
        "iat": now,
        "exp": now + 300,
    }
    signed = ".".join(part(json.dumps(p).encode()) for p in (header, claims))
    signature = (
        b"" if key is None else hmac.new(key.encode(), signed.encode(), hashlib.sha256).digest()
    )
    return f"{signed}.{part(signature)}"


def protected_gets() -> list[str]:
    """Every GET that needs a login, from the API contract. Relative to /api/v1."""
    paths = json.loads(OPENAPI.read_text())["paths"]
    return [
        re.sub(r"\{\w+\}", NO_ID, path.removeprefix("/api/v1"))
        for path, operations in paths.items()
        if operations.get("get", {}).get("security")
    ]


class Smoke:
    def __init__(self, api: str | None, web: str | None):
        self.api = api.rstrip("/") if api else None
        self.web = web.rstrip("/") if web else None
        self.failed: list[str] = []

    def run(self, *, write_journey=False, wait=0) -> list[str]:
        """Runs every check that applies and returns the names of the failed ones."""
        if self.api:
            self.wait_for_api(wait)
            self.check("API is healthy", self.api_healthy)
            self.check("API is only served over HTTPS", lambda: self.https_only(self.api))
            self.check("API routes need a login", self.routes_need_login)
            self.check("API rejects forged tokens", self.forged_tokens_rejected)
            self.check("API reaches its user database", self.unknown_login_rejected)
            self.check("API has DEBUG off", self.debug_off)
            self.check("API ignores unknown hosts", self.unknown_host_rejected)
            self.check("API sends security headers", self.api_security_headers)
        if self.api and self.web:
            self.check("CORS allows the web app", self.cors_allows_web)
            self.check("CORS refuses other origins", self.cors_refuses_others)
        if self.web:
            self.check("Web app is only served over HTTPS", lambda: self.https_only(self.web))
            self.check("Web app is served", self.web_index)
            self.check("Web app's build is complete", self.web_assets)
            self.check("Deep links open the web app", self.deep_links)
        if self.api and self.web:
            self.check("Web app calls this API", self.bundle_calls_api)
        if self.api and write_journey:
            self.check("A new user can use the app", self.write_journey)
        return self.failed

    def check(self, name, run):
        try:
            run()
        except CheckFailed as e:
            self.failed.append(name)
            print(f"FAIL  {name}\n      {e}")
        else:
            print(f"ok    {name}")

    # --- API ---

    def wait_for_api(self, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            try:
                return self.api_healthy()
            except CheckFailed:
                time.sleep(1)

    def api_healthy(self):
        r = request("GET", f"{self.api}/health")
        expect(r.status == 200, f"GET /health answered {r.status}")
        expect(r.json() == {"status": "ok"}, f"GET /health said {r.text[:80]!r}")

    def https_only(self, url):
        parts = urlsplit(url)
        if parts.hostname in LOCAL_HOSTS:
            return
        expect(parts.scheme == "https", f"{url} isn't an https:// URL")
        if parts.port not in (None, 443):
            return
        plain = f"http://{parts.hostname}{parts.path}"
        try:
            r = request("GET", plain)
        except CheckFailed:
            return  # nothing listens on port 80, which is fine too
        expect(
            r.status in (301, 302, 307, 308) and r.header("Location").startswith("https://"),
            f"{plain} answered {r.status} instead of redirecting to https",
        )

    def routes_need_login(self):
        routes = protected_gets()
        expect(len(routes) >= 10, f"only {len(routes)} protected routes in {OPENAPI}")
        answers = {path: request("GET", f"{self.api}{path}").status for path in routes}
        wrong = {path: status for path, status in answers.items() if status != 401}
        expect(not wrong, f"expected 401 without a token, got {wrong}")

    def forged_tokens_rejected(self):
        tokens = {"garbage": "not-a-token", "unsigned": forged_token(None)}
        tokens |= {f"signed with the published key {k!r}": forged_token(k) for k in PUBLISHED_KEYS}
        for kind, token in tokens.items():
            r = request("GET", f"{self.api}/auth/me", token=token)
            # A token that verifies also gets a 401, because its user doesn't
            # exist. The error code tells the two apart.
            expect(
                r.status == 401 and "token_not_valid" in r.text,
                f"token {kind}: {r.status} {r.text[:120]}",
            )

    def unknown_login_rejected(self):
        # /health doesn't touch the database; looking up a user does.
        r = request(
            "POST",
            f"{self.api}/auth/login",
            data={"email": "smoke-nobody@example.com", "password": secrets.token_urlsafe()},
        )
        expect(r.status == 401, f"login for an unknown user answered {r.status}, not 401")

    def debug_off(self):
        r = request("GET", f"{self.api}/smoke-no-such-route")
        expect(r.status == 404, f"unknown route answered {r.status}, not 404")
        expect("DEBUG = True" not in r.text, "the 404 page is Django's debug page")

    def unknown_host_rejected(self):
        r = request("GET", f"{self.api}/health", headers={"Host": "smoke.invalid"})
        expect(r.status >= 300, f"answered {r.status} for Host: smoke.invalid (ALLOWED_HOSTS?)")

    def api_security_headers(self):
        r = request("GET", f"{self.api}/health")
        value = r.header("X-Content-Type-Options")
        expect(value == "nosniff", f"X-Content-Type-Options is {value!r}, not 'nosniff'")

    # --- CORS ---

    def _preflight(self, origin) -> Response:
        return request(
            "OPTIONS",
            f"{self.api}/accounts",
            headers={
                "Origin": origin,
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "authorization,content-type",
            },
        )

    def cors_allows_web(self):
        parts = urlsplit(self.web)
        origin = f"{parts.scheme}://{parts.netloc}"
        r = self._preflight(origin)
        expect(r.status in (200, 204), f"preflight answered {r.status}")
        allowed = r.header("Access-Control-Allow-Origin")
        expect(allowed == origin, f"preflight from {origin} allows {allowed!r}")
        headers = r.header("Access-Control-Allow-Headers").lower()
        expect("authorization" in headers and "content-type" in headers, f"allows only {headers!r}")
        expect("POST" in r.header("Access-Control-Allow-Methods"), "preflight doesn't allow POST")

    def cors_refuses_others(self):
        for origin in ("https://smoke.invalid", "null"):
            allowed = self._preflight(origin).header("Access-Control-Allow-Origin")
            expect(not allowed, f"preflight from {origin} allows {allowed!r}")

    # --- Web app ---

    def web_index(self):
        r = request("GET", f"{self.web}/")
        expect(r.status == 200, f"/ answered {r.status}")
        expect("text/html" in r.header("Content-Type"), f"/ is {r.header('Content-Type')!r}")
        expect("flutter_bootstrap.js" in r.text, "/ isn't the Flutter app's index.html")

    def _script(self, name) -> str:
        # A missing file gets index.html with a 200 (the deep link routing), so
        # the status alone doesn't prove the file was uploaded.
        r = request("GET", f"{self.web}/{name}")
        kind = r.header("Content-Type")
        expect(r.status == 200 and "javascript" in kind, f"/{name}: {r.status}, {kind!r}")
        return r.text

    def web_assets(self):
        self._script("flutter_bootstrap.js")
        self._script("main.dart.js")

    def deep_links(self):
        index = request("GET", f"{self.web}/").body
        for path in ("/goals", f"/goals/{NO_ID}"):
            r = request("GET", f"{self.web}{path}")
            expect(r.status == 200 and r.body == index, f"{path}: {r.status}, not index.html")

    def bundle_calls_api(self):
        expect(self.api in self._script("main.dart.js"), f"main.dart.js doesn't mention {self.api}")

    # --- Write journey (opt-in) ---

    def write_journey(self):
        email = f"smoke-{secrets.token_hex(8)}@example.com"
        credentials = {"email": email, "password": secrets.token_urlsafe(24)}
        token = None

        def call(method, path, status, data=None):
            r = request(method, f"{self.api}{path}", data=data, token=token)
            expect(r.status == status, f"{method} {path}: {r.status} {r.text[:200]}")
            return r.json() if r.body else None

        call("POST", "/auth/signup", 201, credentials)
        print(f"      signed up {email}")
        token = call("POST", "/auth/login", 200, credentials)["access"]
        expect(call("GET", "/auth/me", 200)["email"] == email, "/auth/me is someone else")

        created = []

        def create(path, data):
            item = call("POST", path, 201, data)["id"]
            created.append(f"{path}/{item}")
            return item

        try:
            account = create("/accounts", {"name": "Smoke", "balance": "100.00"})
            category = create(
                "/budget/categories",
                {"name": "Smoke", "limit_amount": "50.00", "category_type": "expense"},
            )
            goal = create(
                "/goals", {"name": "Smoke", "target_amount": "10.00", "type": "short_term"}
            )
            links = {"account_id": account, "budget_category_id": category}
            create("/expenses", {**links, "amount": "10.00", "date": "2026-01-15"})
            balance = call("GET", f"/accounts/{account}", 200)["balance"]
            expect(balance == "90.00", f"balance is {balance} after spending 10 of 100")

            # Each combination needs its own Firestore index. A missing or
            # still-building one is a 500 here.
            for path in ("/expenses", "/income/extra"):
                for names in ([], ["account_id"], ["budget_category_id"], list(links)):
                    query = urlencode({name: links[name] for name in names})
                    found = call("GET", f"{path}?{query}", 200)
                    expected = 1 if path == "/expenses" else 0
                    expect(len(found) == expected, f"{path}?{query} found {len(found)}")
            for path in (
                f"/allocations?goal_id={goal}",
                "/allocations",
                "/allocations/summary",
                "/income/sources",
                "/goals",
                f"/goals/{goal}/subgoals",
                "/budget/categories",
                "/accounts",
                "/dashboard/summary",
            ):
                call("GET", path, 200)
        finally:
            leftovers = [
                path
                for path in reversed(created)
                if request("DELETE", f"{self.api}{path}", token=token).status != 204
            ]
        expect(not leftovers, f"couldn't delete {leftovers}")


def main() -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--api-url", help="e.g. https://api.example.com/api/v1")
    parser.add_argument("--web-url", help="e.g. https://app.example.com")
    parser.add_argument(
        "--write-journey", action="store_true", help="also create a throwaway user (see above)"
    )
    parser.add_argument(
        "--wait", type=int, default=30, help="seconds to wait for the API to come up (default 30)"
    )
    args = parser.parse_args()
    if not (args.api_url or args.web_url):
        parser.error("give --api-url, --web-url or both")
    for url in filter(None, (args.api_url, args.web_url)):
        if not re.match(r"https?://[^/]", url):
            parser.error(f"not an http(s) URL: {url}")
    if args.write_journey and not args.api_url:
        parser.error("--write-journey needs --api-url")

    failed = Smoke(args.api_url, args.web_url).run(write_journey=args.write_journey, wait=args.wait)
    print(f"\n{len(failed)} check(s) failed." if failed else "\nAll checks passed.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
