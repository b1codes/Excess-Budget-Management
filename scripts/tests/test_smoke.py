"""Proves that every check in smoke.py can fail: a small fake deployment is
broken in one way at a time, and exactly the matching check must notice.

    python3 -m unittest discover scripts/tests
"""

import contextlib
import io
import json
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import smoke  # noqa: E402
import spa_server  # noqa: E402

# What breaks -> the check that must fail.
API_FAULTS = {
    "health says 500": "API is healthy",
    "health is a web page": "API is healthy",
    "one open route": "API routes need a login",
    "routes answer 500": "API routes need a login",
    "example signing key": "API rejects forged tokens",
    "unsigned tokens accepted": "API rejects forged tokens",
    "user database down": "API reaches its user database",
    "debug on": "API has DEBUG off",
    "any host accepted": "API ignores unknown hosts",
    "no nosniff": "API sends security headers",
    "no CORS": "CORS allows the web app",
    "CORS without authorization": "CORS allows the web app",
    "CORS for everyone": "CORS refuses other origins",
    "sign up broken": "A new user can use the app",
}
WEB_FAULTS = {
    "no index": "Web app is served",
    "no main.dart.js": "Web app's build is complete",
    "no deep links": "Deep links open the web app",
    "built for another API": "Web app calls this API",
}


class FakeApi(BaseHTTPRequestHandler):
    fault = None
    web_origin = None

    def answer(self, status, body=None, **headers):
        data = json.dumps(body).encode() if isinstance(body, dict) else (body or b"")
        self.send_response(status)
        if self.fault != "no nosniff":
            self.send_header("X-Content-Type-Options", "nosniff")
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        fault, path = self.fault, self.path.removeprefix("/api/v1")
        if self.headers["Host"] == "smoke.invalid" and fault != "any host accepted":
            return self.answer(400)
        if path == "/health":
            if fault == "health says 500":
                return self.answer(500)
            page = fault == "health is a web page"
            return self.answer(200, b"<html>" if page else {"status": "ok"})
        if path == "/smoke-no-such-route":
            return self.answer(404, b"because DEBUG = True" if fault == "debug on" else b"")
        if token := self.headers.get("Authorization", "").removeprefix("Bearer "):
            accepted = {
                "example signing key": smoke.forged_token(smoke.PUBLISHED_KEYS[0]),
                "unsigned tokens accepted": smoke.forged_token(None),
            }.get(fault)
            # Same header and claims, give or take a second on the clock.
            known = accepted and token.split(".")[0] == accepted.split(".")[0]
            return self.answer(401, {"code": "user_not_found" if known else "token_not_valid"})
        if fault == "routes answer 500":
            return self.answer(500)
        return self.answer(200 if fault == "one open route" and path == "/goals" else 401)

    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        if self.path.endswith("/auth/login"):
            return self.answer(500 if self.fault == "user database down" else 401)
        return self.answer(500)

    def do_OPTIONS(self):
        origin = self.headers["Origin"]
        everyone = self.fault == "CORS for everyone"
        if self.fault == "no CORS" or not (everyone or origin == self.web_origin):
            return self.answer(200)
        allowed = "content-type"
        if self.fault != "CORS without authorization":
            allowed += ", authorization"
        self.answer(
            200,
            Access_Control_Allow_Origin=origin,
            Access_Control_Allow_Headers=allowed,
            Access_Control_Allow_Methods="GET, POST",
        )

    def log_message(self, *args):
        pass


@contextlib.contextmanager
def running(server):
    threading.Thread(target=server.serve_forever, args=(0.01,), daemon=True).start()
    try:
        yield f"http://localhost:{server.server_address[1]}"
    finally:
        server.shutdown()
        server.server_close()


def failures(fault=None, **options) -> list[str]:
    handler = type("Api", (FakeApi,), {"fault": fault})
    with (
        tempfile.TemporaryDirectory() as build,
        running(spa_server.LocalServer(("127.0.0.1", 0), handler)) as api,
        running(spa_server.serve(build, 0)) as web,
        contextlib.redirect_stdout(io.StringIO()),
    ):
        handler.web_origin = web
        api += "/api/v1"
        files = {
            "index.html": '<script src="flutter_bootstrap.js">',
            "flutter_bootstrap.js": "",
            "main.dart.js": "https://other.example.com" if "another API" in (fault or "") else api,
        }
        if fault == "no index":
            files["index.html"] = "<h1>Welcome to nginx!</h1>"
        if fault == "no main.dart.js":
            del files["main.dart.js"]
        if fault == "no deep links":
            files["goals"] = "something else"
        for name, content in files.items():
            Path(build, name).write_text(content)
        return smoke.Smoke(api, web).run(**options)


class SmokeTest(unittest.TestCase):
    def test_working_deployment_passes(self):
        self.assertEqual(failures(), [])

    def test_each_fault_fails_its_check(self):
        for fault, check in {**API_FAULTS, **WEB_FAULTS}.items():
            with self.subTest(fault):
                failed = failures(fault, write_journey=fault == "sign up broken")
                if fault == "no main.dart.js":  # it can't mention the API either
                    failed.remove("Web app calls this API")
                self.assertEqual(failed, [check])

    def test_api_that_is_down_fails(self):
        with contextlib.redirect_stdout(io.StringIO()):
            failed = smoke.Smoke("http://localhost:9/api/v1", None).run()
        self.assertIn("API is healthy", failed)

    def test_https_is_required_except_locally(self):
        def answer(status, location=""):
            return mock.patch.object(
                smoke, "request", return_value=smoke.Response(status, {"Location": location}, b"")
            )

        check = smoke.Smoke(None, None).https_only
        check("http://localhost:8000/api/v1")
        with answer(301, "https://app.example.com/"):
            check("https://app.example.com")
            with self.assertRaises(smoke.CheckFailed):
                check("http://app.example.com")
        for insecure in (answer(200), answer(301, "http://www.example.com/")):
            with insecure, self.assertRaises(smoke.CheckFailed):
                check("https://app.example.com")

    def test_only_get_routes_that_need_a_login_are_probed(self):
        routes = smoke.protected_gets()
        self.assertIn("/auth/me", routes)
        self.assertIn(f"/goals/{smoke.NO_ID}", routes)
        self.assertNotIn("/health", routes)

    def test_read_only_unless_asked(self):
        sent = []
        real = smoke.request

        def record(method, url, **kwargs):
            sent.append((method, url.split("/api/v1")[-1]))
            return real(method, url, **kwargs)

        with mock.patch.object(smoke, "request", record):
            failures()
        writes = {(m, path) for m, path in sent if m not in ("GET", "OPTIONS")}
        self.assertEqual(writes, {("POST", "/auth/login")})


if __name__ == "__main__":
    unittest.main()
