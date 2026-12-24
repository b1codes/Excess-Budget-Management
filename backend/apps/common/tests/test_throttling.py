"""Rate limits (apps/common/throttling.py).

settings_test.py turns them off for the rest of the suite. Here `limits` turns
on just the scopes a test names, with an empty cache.
"""

import importlib
from unittest.mock import patch

import pytest
from django.core.cache import cache
from django.test import Client, RequestFactory

from apps.common import throttling
from apps.common.exceptions import RateLimitedError
from apps.common.tests.test_api_contract import PUBLIC_ROUTES
from apps.common.throttling import Throttle, client_ip
from apps.users.tests.factories import UserFactory
from config.env import Rate
from conftest import JsonApi

pytestmark = pytest.mark.django_db

REPLY = {"allocations": [], "reasoning": "nothing to do"}


@pytest.fixture(autouse=True)
def _empty_cache():
    cache.clear()
    yield
    cache.clear()


@pytest.fixture
def limits(settings):
    def set_limits(**rates):
        settings.THROTTLE_RATES = {**settings.THROTTLE_RATES, **rates}

    return set_limits


@pytest.fixture
def clock():
    """Controls time for the throttles. clock(30) moves on 30 seconds."""
    now = [1_800_000_000.0]
    with patch.object(throttling.time, "time", lambda: now[0]):

        def advance(seconds):
            now[0] += seconds

        yield advance


def _from_ip(ip: str) -> JsonApi:
    return JsonApi(Client(REMOTE_ADDR=ip))


def _login(client, email="alice@example.com", password="wrong"):
    return client.post("/auth/login", {"email": email, "password": password})


# --- Every sensitive endpoint is limited ----------------------------------------


BODIES = {
    "signup": ("/auth/signup", {"email": "not-an-email"}),
    "login": ("/auth/login", {"email": "a@example.com", "password": "x"}),
    "refresh": ("/auth/refresh", {"refresh": "x"}),
    "password_reset_request": ("/auth/password-reset/request", {"email": "a@example.com"}),
    "password_reset_confirm": ("/auth/password-reset/confirm", {"token": "x"}),
}


def test_every_public_write_is_covered_here():
    # Public endpoints are the ones a stranger can hammer: a new one has to
    # choose a limit, and prove it below.
    public_writes = {path for method, path in PUBLIC_ROUTES if method == "POST"}
    assert public_writes == {f"/api/v1{path}" for path, _ in BODIES.values()}


@pytest.mark.parametrize("scope", BODIES)
def test_public_endpoint_is_limited_per_ip(limits, scope):
    limits(**{scope: Rate(2, 60)})
    path, body = BODIES[scope]
    here, elsewhere = _from_ip("192.0.2.1"), _from_ip("192.0.2.2")

    assert [here.post(path, body).status_code == 429 for _ in range(3)] == [False, False, True]
    assert elsewhere.post(path, body).status_code != 429


def test_endpoints_are_counted_separately(limits):
    limits(login=Rate(1, 60), refresh=Rate(1, 60))
    client = _from_ip("192.0.2.1")
    assert _login(client).status_code == 401
    assert client.post("/auth/refresh", {"refresh": "x"}).status_code == 401
    assert _login(client).status_code == 429


# --- The response ---------------------------------------------------------------


def test_response_envelope_and_retry_after(limits, clock):
    limits(login=Rate(1, 600))
    client = _from_ip("192.0.2.1")
    _login(client)
    clock(30)
    r = _login(client)

    assert r.status_code == 429
    assert r["Retry-After"] == "570"
    assert r.json() == {
        "error": {
            "code": "rate_limited",
            "message": "Too many attempts. Please try again in 10 minutes.",
            "details": {"retry_after": 570},
        }
    }


@pytest.mark.parametrize(
    "seconds,text", [(1, "1 second"), (59, "59 seconds"), (60, "1 minute"), (61, "2 minutes")]
)
def test_wait_is_readable(seconds, text):
    assert RateLimitedError(seconds).message.endswith(f"in {text}.")


def test_allowed_again_after_the_advertised_wait(limits, clock):
    limits(login=Rate(2, 60))
    client = _from_ip("192.0.2.1")
    _login(client)
    clock(20)
    _login(client)
    clock(10)
    wait = int(_login(client)["Retry-After"])
    assert wait == 30  # when the first attempt is a minute old

    clock(wait - 1)
    assert _login(client).status_code == 429
    clock(1)
    assert _login(client).status_code == 401
    # The second attempt still counts, so there was room for only one.
    assert _login(client).status_code == 429


# --- Accounts -------------------------------------------------------------------


def test_guessing_one_account_from_many_ips_is_limited(limits, user):
    limits(login_account=Rate(3, 900))
    for n in range(3):
        assert _login(_from_ip(f"192.0.2.{n}"), user.email).status_code == 401
    # Case doesn't get around it, and even the right password waits.
    assert _login(_from_ip("192.0.2.9"), "Alice@Example.com").status_code == 429
    assert _login(_from_ip("192.0.2.9"), user.email, "alicepass!").status_code == 429
    assert _login(_from_ip("192.0.2.9"), "someone-else@example.com").status_code == 401


def test_one_address_cannot_lock_the_owner_out(limits, user):
    # Regression: the only limit was for the whole account, so anyone who knew
    # the email could keep its owner out.
    limits(login_account_ip=Rate(2, 900), login_account=Rate(4, 900))
    attacker, owner = _from_ip("192.0.2.1"), _from_ip("192.0.2.2")
    statuses = [_login(attacker, user.email).status_code for _ in range(6)]
    # Refused attempts don't count towards the account's own limit.
    assert statuses == [401, 401, 429, 429, 429, 429]
    # Case doesn't get around it.
    assert _login(attacker, "Alice@Example.com").status_code == 429
    assert _login(owner, user.email, "alicepass!").status_code == 200


def test_one_address_alone_stays_under_the_account_limit():
    rates = importlib.import_module("config.settings").THROTTLE_RATES
    per_ip, account = rates["login_account_ip"], rates["login_account"]
    assert per_ip.seconds == account.seconds
    assert per_ip.limit < account.limit


def test_successful_logins_do_not_count_against_the_account(limits, user):
    limits(login_account_ip=Rate(2, 900), login_account=Rate(2, 900))
    client = _from_ip("192.0.2.1")
    assert {_login(client, user.email, "alicepass!").status_code for _ in range(5)} == {200}


def test_unknown_accounts_are_limited_like_real_ones(limits, user):
    limits(login_account_ip=Rate(2, 900))
    client = _from_ip("192.0.2.1")
    outcomes = {
        email: [_login(client, email).status_code for _ in range(3)]
        for email in (user.email, "nobody@example.com")
    }
    assert set(map(tuple, outcomes.values())) == {(401, 401, 429)}


def test_reset_emails_to_one_address_are_limited(limits, user, mailoutbox):
    limits(password_reset_account=Rate(2, 3600))
    for email in (user.email, "nobody@example.com"):
        statuses = [
            _from_ip(f"192.0.2.{n}")
            .post("/auth/password-reset/request", {"email": email})
            .status_code
            for n in range(3)
        ]
        assert statuses == [204, 204, 429]
    assert len(mailoutbox) == 2


def test_suggestions_are_limited_per_user_before_calling_gemini(limits, api, other_api):
    limits(suggestions=Rate(2, 3600))
    body = {"excess_funds": "10.00"}
    with patch("apps.suggestions.services.call_gemini", return_value=REPLY) as gemini:
        assert [api.post("/suggestions/generate", body).status_code for _ in range(3)] == [
            200,
            200,
            429,
        ]
        assert gemini.call_count == 2
        # Same IP address, different user.
        assert other_api.post("/suggestions/generate", body).status_code == 200


# --- Identifying the caller -----------------------------------------------------


@pytest.mark.parametrize(
    "proxies,forwarded,expected",
    [
        # No proxies: the header can only have come from the client.
        (0, "203.0.113.7", "192.0.2.1"),
        (1, "203.0.113.7", "203.0.113.7"),
        # The client sent its own header; the proxy appended the real address.
        (1, "1.1.1.1, 203.0.113.7", "203.0.113.7"),
        (2, "1.1.1.1, 203.0.113.7, 10.0.0.5", "203.0.113.7"),
        # Didn't come through all the proxies.
        (2, "203.0.113.7", "192.0.2.1"),
        (1, "", "192.0.2.1"),
        # One IPv6 subscriber, one key.
        (1, "2001:db8:1:2:aaaa::1", "2001:db8:1:2::/64"),
        (1, "::ffff:203.0.113.7", "203.0.113.7"),
        (1, "unknown", "unknown"),
    ],
)
def test_client_ip(settings, proxies, forwarded, expected):
    settings.NUM_PROXIES = proxies
    request = RequestFactory().get(
        "/", REMOTE_ADDR="192.0.2.1", headers={"X-Forwarded-For": forwarded}
    )
    assert client_ip(request) == expected


def test_forged_forwarded_for_does_not_evade_the_limit(limits, settings):
    settings.NUM_PROXIES = 1
    limits(login=Rate(1, 60))
    statuses = [
        _login(JsonApi(Client(HTTP_X_FORWARDED_FOR=f"10.9.8.{n}, 203.0.113.7"))).status_code
        for n in range(2)
    ]
    assert statuses == [401, 429]


# --- Storage --------------------------------------------------------------------


def test_limits_hold_across_workers_with_the_production_cache(limits, settings):
    # The migration made the table; the settings are the real ones. Workers share
    # nothing but the database, so use a new Throttle for every request.
    production = importlib.import_module("config.settings")
    settings.CACHES = production.CACHES
    limits(login=Rate(2, 60))
    request = RequestFactory().get("/", REMOTE_ADDR="192.0.2.1")
    assert [Throttle("login").allow_request(request) for _ in range(3)] == [True, True, False]


def test_no_personal_data_in_cache_keys():
    assert "alice" not in throttling._key("login_account", "alice@example.com")


def test_users_are_told_apart(limits):
    limits(suggestions=Rate(1, 60))
    throttle = Throttle("suggestions")
    for user in UserFactory.create_batch(2):
        request = RequestFactory().get("/")
        request.auth = user
        assert throttle.allow_request(request)
        assert not throttle.allow_request(request)
        assert throttle.wait() == pytest.approx(60, abs=1)
