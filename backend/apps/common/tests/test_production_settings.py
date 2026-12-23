"""config/settings.py as production loads it, and the system checks that guard it."""

import runpy
from pathlib import Path
from unittest.mock import patch

import pytest
from django.conf import settings as current
from django.core.checks import run_checks
from django.core.exceptions import ImproperlyConfigured
from django.test import Client, override_settings
from django.urls import clear_url_caches

import config.urls
from config.env import Rate

PRODUCTION = {
    "DJANGO_SECRET_KEY": "p" * 25 + "0123456789abcdefghijklmnopqrstuvwxyz",
    "JWT_SIGNING_KEY": "j" * 25 + "0123456789abcdefghijklmnopqrstuvwxyz",
    "DJANGO_ALLOWED_HOSTS": "api.example.com",
    "DJANGO_NUM_PROXIES": "1",
    "CORS_ALLOWED_ORIGINS": "https://app.example.com",
    "EMAIL_BACKEND": "django.core.mail.backends.smtp.EmailBackend",
    "PASSWORD_RESET_URL_TEMPLATE": "https://app.example.com/#/reset?token={token}",
}


def load(**env) -> dict:
    """The settings a server started with exactly this environment would have."""
    path = Path(current.BASE_DIR) / "config" / "settings.py"
    with (
        patch.dict("os.environ", {**PRODUCTION, **env}, clear=True),
        patch("dotenv.load_dotenv"),  # a developer's .env isn't part of the test
    ):
        loaded = runpy.run_path(str(path))
    # The test database stays in use whatever the settings say.
    return {k: v for k, v in loaded.items() if k.isupper() and k != "DATABASES"}


def problems(**env) -> set[str]:
    with override_settings(**load(**env)):
        found = run_checks(tags=["security"], include_deployment_checks=True)
        return {p.id for p in found if not p.is_silenced()}


# --- Settings -------------------------------------------------------------------


def test_production_is_hardened_by_default():
    s = load()
    assert s["DEBUG"] is False
    assert s["SECURE_SSL_REDIRECT"] is True
    assert s["SECURE_PROXY_SSL_HEADER"] == ("HTTP_X_FORWARDED_PROTO", "https")
    assert s["SECURE_HSTS_SECONDS"] == 31536000
    assert s["SESSION_COOKIE_SECURE"] and s["CSRF_COOKIE_SECURE"]
    assert s["ADMIN_ENABLED"] is False
    assert all(isinstance(rate, Rate) for rate in s["THROTTLE_RATES"].values())


def test_local_development_works_over_http():
    s = load(DJANGO_DEBUG="true", DJANGO_NUM_PROXIES="", DJANGO_ADMIN_ENABLED="yes")
    assert s["SECURE_SSL_REDIRECT"] is False
    assert s["SECURE_HSTS_SECONDS"] == 0
    assert not s["SESSION_COOKIE_SECURE"] and not s["CSRF_COOKIE_SECURE"]
    assert "SECURE_PROXY_SSL_HEADER" not in s
    assert s["ADMIN_ENABLED"] is True


def test_https_can_be_turned_off_without_debug():
    # What frontend/tool/e2e.sh runs with.
    s = load(DJANGO_SECURE_SSL="false")
    assert s["DEBUG"] is False
    assert s["SECURE_SSL_REDIRECT"] is False and s["SECURE_HSTS_SECONDS"] == 0


def test_forwarded_proto_is_not_trusted_without_a_proxy():
    # Otherwise a client could claim to be on HTTPS.
    assert "SECURE_PROXY_SSL_HEADER" not in load(DJANGO_NUM_PROXIES="0")


def test_empty_jwt_signing_key_falls_back_to_the_secret_key():
    # Regression: JWT_SIGNING_KEY= (set but empty) signed sessions with "".
    s = load(JWT_SIGNING_KEY="")
    assert s["NINJA_JWT"]["SIGNING_KEY"] == PRODUCTION["DJANGO_SECRET_KEY"]


@pytest.mark.parametrize(
    "raw,rate",
    [("5/m", Rate(5, 60)), ("5/15m", Rate(5, 900)), ("1000/h", Rate(1000, 3600)), ("OFF", None)],
)
def test_rates_come_from_the_environment(raw, rate):
    assert load(THROTTLE_LOGIN=raw)["THROTTLE_RATES"]["login"] == rate


@pytest.mark.parametrize(
    "env",
    [
        {"THROTTLE_LOGIN": "lots"},
        {"THROTTLE_LOGIN": "0/m"},
        {"THROTTLE_LOGIN": "5/0m"},
        {"DJANGO_SECURE_SSL": "flase"},
        {"DJANGO_NUM_PROXIES": "-1"},
    ],
    ids=str,
)
def test_malformed_values_stop_startup(env):
    with pytest.raises(ImproperlyConfigured, match=next(iter(env))):
        load(**env)


def test_connection_reuse_is_configurable():
    with patch.dict("os.environ", PRODUCTION | {"DATABASE_CONN_MAX_AGE": "60"}, clear=True):
        with patch("dotenv.load_dotenv"):
            path = Path(current.BASE_DIR) / "config" / "settings.py"
            assert runpy.run_path(str(path))["DATABASES"]["default"]["CONN_MAX_AGE"] == 60


def test_unhandled_errors_are_logged_in_production():
    # Regression: Django's default logging prints nothing with DEBUG off.
    django = load()["LOGGING"]["loggers"]["django"]
    handler = load()["LOGGING"]["handlers"][django["handlers"][0]]
    assert handler["class"] == "logging.StreamHandler"
    assert "filters" not in handler


# --- System checks --------------------------------------------------------------


def test_a_proper_production_environment_passes_every_check():
    assert problems() == set()


@pytest.mark.parametrize(
    "env,expected",
    [
        ({"DJANGO_SECRET_KEY": "replace-me-with-a-long-random-string"}, "common.E001"),
        ({"JWT_SIGNING_KEY": "short"}, "common.E001"),
        ({"JWT_SIGNING_KEY": ""}, "common.W001"),
        ({"DJANGO_ALLOWED_HOSTS": "api.example.com,*"}, "common.E002"),
        ({"DJANGO_ALLOWED_HOSTS": ""}, "security.W020"),
        ({"CORS_ALLOWED_ORIGINS": "http://app.example.com"}, "common.W002"),
        ({"EMAIL_BACKEND": "django.core.mail.backends.console.EmailBackend"}, "common.W003"),
        (
            {"PASSWORD_RESET_URL_TEMPLATE": "http://localhost:3000/#/reset?token={token}"},
            "common.W004",
        ),
        (
            {"PASSWORD_RESET_URL_TEMPLATE": "https://app.example.com/reset?token={token}"},
            "common.W006",
        ),
        ({"THROTTLE_LOGIN": "off"}, "common.W005"),
        ({"DJANGO_SECURE_SSL": "false"}, "security.W008"),
        ({"DJANGO_DEBUG": "true"}, "security.W018"),
    ],
    ids=lambda v: v if isinstance(v, str) else "=".join(next(iter(v.items()))),
)
def test_unsafe_settings_are_reported(env, expected):
    assert expected in problems(**env)


def test_settings_without_an_environment_variable_are_checked_too():
    with override_settings(
        **{
            **load(),
            "CORS_ALLOW_ALL_ORIGINS": True,
            "CACHES": {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}},
        }
    ):
        ids = {p.id for p in run_checks(tags=["security"], include_deployment_checks=True)}
    assert {"common.E003", "common.E004"} <= ids


# --- Responses ------------------------------------------------------------------


@pytest.fixture
def production(settings):
    for name, value in load().items():
        if name.startswith(("SECURE_", "SESSION_", "CSRF_", "X_FRAME", "ALLOWED_HOSTS")):
            setattr(settings, name, value)
    return Client(headers={"host": "api.example.com"})


def test_http_is_redirected_to_https(production):
    r = production.get("/api/v1/dashboard")
    assert r.status_code == 301
    assert r["Location"] == "https://api.example.com/api/v1/dashboard"


def test_health_answers_over_http_for_load_balancers(production):
    assert production.get("/api/v1/health").status_code == 200


def test_security_headers_behind_a_tls_proxy(production):
    r = production.get("/api/v1/health", headers={"X-Forwarded-Proto": "https"})
    assert r.status_code == 200
    assert r["Strict-Transport-Security"] == "max-age=31536000; includeSubDomains"
    assert r["X-Content-Type-Options"] == "nosniff"
    assert r["X-Frame-Options"] == "DENY"
    assert r["Referrer-Policy"] == "same-origin"
    assert r["Content-Security-Policy"] == "default-src 'none'; frame-ancestors 'none'"
    assert r["Cache-Control"] == "no-store"


def test_api_docs_page_is_not_broken_by_the_json_policy(client):
    r = client.get("/api/v1/docs")
    assert r.status_code == 200
    assert "Content-Security-Policy" not in r


@pytest.mark.django_db
@pytest.mark.parametrize("enabled,status", [(True, 302), (False, 404)])
def test_admin_is_only_served_when_enabled(settings, client, enabled, status):
    settings.ADMIN_ENABLED = enabled
    urls = runpy.run_path(config.urls.__file__)["urlpatterns"]
    with patch.object(config.urls, "urlpatterns", urls):
        clear_url_caches()
        try:
            assert client.get("/admin/").status_code == status
        finally:
            clear_url_caches()
