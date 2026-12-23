import os
from pathlib import Path
from datetime import timedelta
from dotenv import load_dotenv

from config.env import env_bool, env_int, env_rate

load_dotenv()

BASE_DIR = Path(__file__).resolve().parent.parent

SECRET_KEY = os.environ["DJANGO_SECRET_KEY"]
DEBUG = os.environ.get("DJANGO_DEBUG", "false").lower() == "true"
ALLOWED_HOSTS = [
    h.strip() for h in os.environ.get("DJANGO_ALLOWED_HOSTS", "").split(",") if h.strip()
]

# Off in production unless asked for; see config/urls.py.
ADMIN_ENABLED = env_bool("DJANGO_ADMIN_ENABLED", default=DEBUG)

# --- HTTPS --------------------------------------------------------------------
# On whenever DEBUG is off. Set DJANGO_SECURE_SSL=false only to run without
# DEBUG over plain HTTP on a private machine (the E2E suite does).
SECURE_SSL = env_bool("DJANGO_SECURE_SSL", default=not DEBUG)

# How many reverse proxies of ours (load balancer, CDN) requests pass through.
# Their X-Forwarded-Proto and X-Forwarded-For are trusted; with 0, those headers
# are ignored, because then only clients could have written them. TLS usually
# ends at the proxy, so with SECURE_SSL on and this left at 0, every request
# would be redirected to HTTPS forever.
NUM_PROXIES = env_int("DJANGO_NUM_PROXIES", default=0)
if NUM_PROXIES:
    SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")

SECURE_SSL_REDIRECT = SECURE_SSL
# Load balancers probe containers directly, over HTTP.
SECURE_REDIRECT_EXEMPT = [r"^api/v1/health$"]
SESSION_COOKIE_SECURE = SECURE_SSL
CSRF_COOKIE_SECURE = SECURE_SSL
SECURE_HSTS_SECONDS = env_int("DJANGO_HSTS_SECONDS", default=31536000) if SECURE_SSL else 0
SECURE_HSTS_INCLUDE_SUBDOMAINS = env_bool("DJANGO_HSTS_INCLUDE_SUBDOMAINS", default=SECURE_SSL)
SECURE_CONTENT_TYPE_NOSNIFF = True
SECURE_REFERRER_POLICY = "same-origin"
X_FRAME_OPTIONS = "DENY"
# W021 asks for HSTS preloading: a commitment for the whole registered domain
# that takes months to undo. That's the domain owner's call, not a default.
SILENCED_SYSTEM_CHECKS = ["security.W021"]

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "corsheaders",
    # Local apps registered as work progresses:
    "apps.common",
    "apps.users",
    "apps.accounts",
    "apps.income",
    "apps.budget",
    "apps.goals",
    "apps.expenses",
    "apps.allocations",
    "apps.suggestions",
    "apps.dashboard",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    # Must run before CommonMiddleware so preflight OPTIONS requests are
    # answered with CORS headers instead of a 405.
    "corsheaders.middleware.CorsMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
    "apps.common.middleware.ApiSecurityHeadersMiddleware",
]

ROOT_URLCONF = "config.urls"
WSGI_APPLICATION = "config.wsgi.application"
ASGI_APPLICATION = "config.asgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ]
        },
    }
]

# Database — lightweight inline DATABASE_URL parser to avoid adding dj-database-url
_db_url = os.environ.get("DATABASE_URL", "")


def _parse_db(url: str) -> dict:
    from urllib.parse import unquote, urlparse

    u = urlparse(url)
    # urlparse leaves percent-escapes in place; credentials containing @ : / etc.
    # must be URL-encoded in DATABASE_URL, so decode them here.
    return {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": u.path.lstrip("/"),
        "USER": unquote(u.username) if u.username else u.username,
        "PASSWORD": unquote(u.password) if u.password else u.password,
        "HOST": u.hostname,
        "PORT": str(u.port or 5432),
    }


DATABASES = (
    {"default": _parse_db(_db_url)}
    if _db_url
    else {"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": BASE_DIR / "db.sqlite3"}}
)

# Shared by every worker process, which rate limiting relies on. The table is
# created by apps/common/migrations/0001_cache_table.py.
CACHES = {
    "default": {
        "BACKEND": "django.core.cache.backends.db.DatabaseCache",
        "LOCATION": "django_cache",
        # Past this many entries Django discards a third of them, live rate-limit
        # history included. The default (300) would let a client flush its own.
        "OPTIONS": {"MAX_ENTRIES": 100_000},
    }
}

# --- Rate limits ----------------------------------------------------------------
# "<count>/<period>", e.g. 20/m or 20/15m, or "off". Per IP address unless noted.
THROTTLE_RATES = {
    "login": env_rate("THROTTLE_LOGIN", "20/m"),
    # Failed attempts on one account from one IP address.
    "login_account_ip": env_rate("THROTTLE_LOGIN_ACCOUNT_IP", "20/15m"),
    # Failed attempts on one account, wherever they come from. Reaching it locks
    # the owner out too, so it's out of reach of any single address.
    "login_account": env_rate("THROTTLE_LOGIN_ACCOUNT", "100/15m"),
    "signup": env_rate("THROTTLE_SIGNUP", "10/h"),
    "refresh": env_rate("THROTTLE_REFRESH", "60/m"),
    "password_reset_request": env_rate("THROTTLE_PASSWORD_RESET_REQUEST", "10/h"),
    # Emails sent to one address.
    "password_reset_account": env_rate("THROTTLE_PASSWORD_RESET_ACCOUNT", "3/h"),
    "password_reset_confirm": env_rate("THROTTLE_PASSWORD_RESET_CONFIRM", "20/h"),
    # Per user. Each one is a paid Gemini call.
    "suggestions": env_rate("THROTTLE_SUGGESTIONS", "20/h"),
}

# Seconds each worker keeps its database connection. 0 opens one per request,
# which is slow and, under load, can run out of ports.
DATABASES["default"]["CONN_MAX_AGE"] = env_int("DATABASE_CONN_MAX_AGE", default=0)

# To stderr, for whatever runs the container to collect. Django's default only
# writes to the console when DEBUG is on, so in production a 500 left no trace.
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {"plain": {"format": "%(asctime)s %(levelname)s %(name)s: %(message)s"}},
    "handlers": {"console": {"class": "logging.StreamHandler", "formatter": "plain"}},
    "root": {"handlers": ["console"], "level": "WARNING"},
    "loggers": {"django": {"handlers": ["console"], "level": "INFO", "propagate": False}},
}

AUTH_USER_MODEL = "users.User"
AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.MinimumLengthValidator",
        "OPTIONS": {"min_length": 8},
    },
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
]

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

LANGUAGE_CODE = "en-us"
TIME_ZONE = "UTC"
USE_I18N = True
USE_TZ = True

STATIC_URL = "static/"

# Email
EMAIL_BACKEND = os.environ.get("EMAIL_BACKEND", "django.core.mail.backends.console.EmailBackend")
DEFAULT_FROM_EMAIL = os.environ.get("DEFAULT_FROM_EMAIL", "no-reply@excess.local")
# The web app's page. Its URLs have a "#", which also keeps the token out of
# server logs.
PASSWORD_RESET_URL_TEMPLATE = os.environ.get(
    "PASSWORD_RESET_URL_TEMPLATE", "http://localhost:3000/#/reset?token={token}"
)

# JWT
NINJA_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(
        minutes=int(os.environ.get("JWT_ACCESS_LIFETIME_MINUTES", "15"))
    ),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=int(os.environ.get("JWT_REFRESH_LIFETIME_DAYS", "7"))),
    # `or`, not a default: JWT_SIGNING_KEY= (set but empty) would otherwise sign
    # sessions with an empty key, which anyone can do.
    "SIGNING_KEY": os.environ.get("JWT_SIGNING_KEY") or SECRET_KEY,
    "ROTATE_REFRESH_TOKENS": True,
    "BLACKLIST_AFTER_ROTATION": False,
}

# Third-party keys
GEMINI_API_KEY = os.environ.get("GEMINI_API_KEY", "")

# CORS (django-cors-headers). The web build is served from its own origin
# (S3 + CloudFront, or `flutter run -d chrome` locally), so every API call is
# cross-origin. Comma-separated, e.g. https://app.example.com. The default
# allowed headers already include Authorization and Content-Type.
CORS_ALLOWED_ORIGINS = [
    o.strip() for o in os.environ.get("CORS_ALLOWED_ORIGINS", "").split(",") if o.strip()
]
