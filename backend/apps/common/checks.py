"""System checks for unsafe production settings.

Run them with `python manage.py check --deploy --fail-level WARNING`, along
with Django's own. Errors are holes; warnings are things to put right before
real users arrive.
"""

from urllib.parse import urlparse

from django.conf import settings
from django.core.checks import Error, Tags, Warning, register

# HS256 keys shorter than the hash are brute-forceable offline (RFC 7518, 3.2).
_MIN_KEY_LENGTH = 32
_PLACEHOLDERS = ("replace-me", "changeme", "change-me", "test-only", "django-insecure")


@register(Tags.security, deploy=True)
def check_signing_keys(app_configs, **kwargs):
    problems = []
    jwt_key = settings.NINJA_JWT["SIGNING_KEY"]
    for name, key in (("DJANGO_SECRET_KEY", settings.SECRET_KEY), ("JWT_SIGNING_KEY", jwt_key)):
        if len(key) < _MIN_KEY_LENGTH or key.lower().startswith(_PLACEHOLDERS):
            problems.append(
                Error(
                    f"{name} is a placeholder or shorter than {_MIN_KEY_LENGTH} characters.",
                    hint="Generate one: python -c 'import secrets; print(secrets.token_urlsafe(64))'",
                    id="common.E001",
                )
            )
    if jwt_key == settings.SECRET_KEY:
        problems.append(
            Warning(
                "JWT_SIGNING_KEY isn't set, so DJANGO_SECRET_KEY signs sessions too.",
                hint="Use a separate key, so that either can be rotated alone.",
                id="common.W001",
            )
        )
    return problems


@register(Tags.security, deploy=True)
def check_hosts(app_configs, **kwargs):
    problems = []
    # An empty list is Django's own security.W020.
    if any(host in ("*", ".") for host in settings.ALLOWED_HOSTS):
        problems.append(
            Error("DJANGO_ALLOWED_HOSTS accepts any host.", hint="List them.", id="common.E002")
        )
    if getattr(settings, "CORS_ALLOW_ALL_ORIGINS", False):
        problems.append(Error("CORS allows every origin.", id="common.E003"))
    insecure = [o for o in settings.CORS_ALLOWED_ORIGINS if urlparse(o).scheme != "https"]
    if insecure:
        problems.append(
            Warning(
                f"CORS_ALLOWED_ORIGINS includes non-HTTPS origins: {', '.join(insecure)}",
                id="common.W002",
            )
        )
    return problems


@register(Tags.security, deploy=True)
def check_password_reset(app_configs, **kwargs):
    problems = []
    if settings.EMAIL_BACKEND.endswith(("console.EmailBackend", "dummy.EmailBackend")):
        problems.append(
            Warning(
                "EMAIL_BACKEND doesn't send email, and the console one writes working "
                "password-reset links to the logs.",
                id="common.W003",
            )
        )
    if urlparse(settings.PASSWORD_RESET_URL_TEMPLATE).scheme != "https":
        problems.append(
            Warning("PASSWORD_RESET_URL_TEMPLATE isn't an https:// link.", id="common.W004")
        )
    if "/#/reset?token={token}" not in settings.PASSWORD_RESET_URL_TEMPLATE:
        problems.append(
            Warning(
                "PASSWORD_RESET_URL_TEMPLATE doesn't lead to the app's reset page, "
                "<app address>/#/reset?token={token}.",
                id="common.W006",
            )
        )
    return problems


@register(Tags.security, deploy=True)
def check_throttling(app_configs, **kwargs):
    problems = []
    off = sorted(scope for scope, rate in settings.THROTTLE_RATES.items() if rate is None)
    if off:
        problems.append(Warning(f"Rate limits are off for: {', '.join(off)}", id="common.W005"))
    backend = settings.CACHES["default"]["BACKEND"]
    if backend.endswith(("LocMemCache", "DummyCache")):
        problems.append(
            Error(
                "Rate limits need a cache that all workers share.",
                hint=f"{backend} is private to each process.",
                id="common.E004",
            )
        )
    return problems
