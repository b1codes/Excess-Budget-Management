"""What a token can and can't be used for: single use, one purpose, and an end
to every session when the password changes or the account is deactivated."""

from datetime import timedelta
from unittest.mock import patch

import jwt
import pytest
from django.core import mail
from django.test import Client
from ninja_jwt.tokens import AccessToken, RefreshToken

from apps.users.models import User
from apps.users.services import issue_tokens
from apps.users.tokens import make_reset_token
from conftest import JsonApi

pytestmark = pytest.mark.django_db

NEW_PASSWORD = "brand-new-pass"


def _bearer(token: str) -> JsonApi:
    return JsonApi(Client(HTTP_AUTHORIZATION=f"Bearer {token}"))


def _reset(anon_api, token, password=NEW_PASSWORD):
    return anon_api.post("/auth/password-reset/confirm", {"token": token, "new_password": password})


def _login(anon_api, user, password):
    return anon_api.post("/auth/login", {"email": user.email, "password": password})


# --- Password-reset tokens ------------------------------------------------------


def test_reset_token_works_once(anon_api, user):
    # Regression: a used link kept working for the rest of the hour, so
    # whoever found it in a mailbox or browser history could set the password again.
    token = make_reset_token(user)
    assert _reset(anon_api, token).status_code == 204
    assert _reset(anon_api, token, "attackers-choice").status_code == 401
    assert _login(anon_api, user, NEW_PASSWORD).status_code == 200


def test_using_one_reset_token_voids_the_others(anon_api, user):
    first, second = make_reset_token(user), make_reset_token(user)
    assert _reset(anon_api, second).status_code == 204
    assert _reset(anon_api, first).status_code == 401


def test_rejected_new_password_does_not_use_up_the_token(anon_api, user):
    token = make_reset_token(user)
    assert _reset(anon_api, token, "password123").status_code == 400
    assert _reset(anon_api, token).status_code == 204


def test_inactive_user_gets_no_reset_email(anon_api, user):
    user.is_active = False
    user.save(update_fields=["is_active"])
    r = anon_api.post("/auth/password-reset/request", {"email": user.email})
    # Same answer as for any address, so it doesn't reveal the account's state.
    assert r.status_code == 204
    assert mail.outbox == []


def test_inactive_user_cannot_use_an_earlier_reset_token(anon_api, user):
    token = make_reset_token(user)
    user.is_active = False
    user.save(update_fields=["is_active"])
    assert _reset(anon_api, token).status_code == 401
    user.refresh_from_db()
    assert user.check_password("alicepass!")


def test_reset_token_cannot_be_repointed_at_another_user(anon_api, user, other_user):
    token = make_reset_token(user).replace(str(user.id), str(other_user.id))
    assert _reset(anon_api, token).status_code == 401


# --- Tokens used for the wrong purpose ------------------------------------------


@pytest.mark.parametrize("kind", ["access", "refresh"])
def test_session_token_is_not_a_reset_token(anon_api, user, kind):
    assert _reset(anon_api, issue_tokens(user)[kind]).status_code == 401


def test_reset_token_is_not_a_session_token(anon_api, user):
    token = make_reset_token(user)
    assert _bearer(token).get("/auth/me").status_code == 401
    assert anon_api.post("/auth/refresh", {"refresh": token}).status_code == 401


def test_refresh_token_is_not_an_access_token_and_vice_versa(anon_api, user):
    tokens = issue_tokens(user)
    assert _bearer(tokens["refresh"]).get("/auth/me").status_code == 401
    assert anon_api.post("/auth/refresh", {"refresh": tokens["access"]}).status_code == 401


@pytest.mark.parametrize("kind", ["unsigned", "wrong_key"])
@pytest.mark.parametrize("token_class", [AccessToken, RefreshToken])
def test_forged_session_tokens_are_rejected(anon_api, user, kind, token_class):
    # Real claims, so that only the signature can be the reason for refusal.
    claims = {**token_class(issue_tokens(user)[token_class.token_type]).payload}
    token = {
        "unsigned": lambda: jwt.encode(claims, None, algorithm="none"),
        "wrong_key": lambda: jwt.encode(claims, "x" * 40, algorithm="HS256"),
    }[kind]()
    if token_class is AccessToken:
        assert _bearer(token).get("/auth/me").status_code == 401
    else:
        assert anon_api.post("/auth/refresh", {"refresh": token}).status_code == 401


# --- Sessions end when they should ----------------------------------------------


def test_password_reset_ends_existing_sessions(anon_api, user):
    # Regression: someone who had got into the account kept refreshing their
    # session forever after the owner reset the password.
    stolen = issue_tokens(user)
    assert _bearer(stolen["access"]).get("/auth/me").status_code == 200

    assert _reset(anon_api, make_reset_token(user)).status_code == 204

    assert anon_api.post("/auth/refresh", {"refresh": stolen["refresh"]}).status_code == 401
    assert _bearer(stolen["access"]).get("/auth/me").status_code == 401
    fresh = _login(anon_api, user, NEW_PASSWORD).json()
    assert _bearer(fresh["access"]).get("/auth/me").status_code == 200
    assert anon_api.post("/auth/refresh", {"refresh": fresh["refresh"]}).status_code == 200


def test_access_token_without_a_session_claim_is_rejected(user):
    # Nothing could end such a session early, so whatever issues one (a new
    # login method, say) must use issue_tokens.
    assert _bearer(str(AccessToken.for_user(user))).get("/auth/me").status_code == 401
    assert _bearer(issue_tokens(user)["access"]).get("/auth/me").status_code == 200


def test_refresh_token_without_a_session_claim_is_rejected(anon_api, user):
    # Issued before sessions were tied to the password: sign in again.
    assert (
        anon_api.post("/auth/refresh", {"refresh": str(RefreshToken.for_user(user))}).status_code
        == 401
    )


def test_deactivating_a_user_ends_their_sessions(anon_api, user):
    tokens = issue_tokens(user)
    user.is_active = False
    user.save(update_fields=["is_active"])
    assert _bearer(tokens["access"]).get("/auth/me").status_code == 401
    assert anon_api.post("/auth/refresh", {"refresh": tokens["refresh"]}).status_code == 401
    assert _login(anon_api, user, "alicepass!").status_code == 401


def test_expired_refresh_token_is_rejected(anon_api, user):
    token = RefreshToken(issue_tokens(user)["refresh"])
    token.set_exp(lifetime=-timedelta(seconds=1))
    assert anon_api.post("/auth/refresh", {"refresh": str(token)}).status_code == 401


def test_tokens_carry_no_personal_data(user):
    for token in issue_tokens(user).values():
        claims = jwt.decode(token, options={"verify_signature": False})
        assert set(claims) == {"token_type", "exp", "iat", "jti", "user_id", "pwd"}
        assert user.password not in str(claims) and user.email not in str(claims)


@pytest.mark.xfail(
    strict=True,
    reason=(
        "CU-86bd3g3df: refresh tokens are rotated but the old one isn't revoked, so a "
        "stolen one works until it expires (7 days). Needs ninja_jwt's token_blacklist "
        "app, and the client to cope with two tabs refreshing at once."
    ),
)
def test_a_rotated_refresh_token_cannot_be_used_again(anon_api, user):
    old = issue_tokens(user)["refresh"]
    assert anon_api.post("/auth/refresh", {"refresh": old}).status_code == 200
    assert anon_api.post("/auth/refresh", {"refresh": old}).status_code == 401


# --- Passwords and addresses ----------------------------------------------------


@pytest.mark.parametrize("password", ["password", "12345678", "iloveyou1"])
def test_common_passwords_are_refused_at_signup(anon_api, password):
    # Regression: AUTH_PASSWORD_VALIDATORS was configured but never applied.
    r = anon_api.post("/auth/signup", {"email": "new@example.com", "password": password})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "weak_password"
    assert "too common" in r.json()["error"]["message"]
    assert not User.objects.filter(email="new@example.com").exists()


def test_signup_refuses_an_existing_address_in_another_case(anon_api, user):
    # Regression: "ALICE@example.com" made a second account, and a password
    # reset for the address then picked one of the two arbitrarily.
    r = anon_api.post("/auth/signup", {"email": "ALICE@example.com", "password": "longenough"})
    assert r.status_code == 409


def test_login_ignores_the_case_of_the_address(anon_api, user):
    # Regression: signup said the account existed and a reset went through, but
    # logging in still needed the address exactly as it was first typed.
    r = anon_api.post("/auth/login", {"email": "ALICE@example.com", "password": "alicepass!"})
    assert r.status_code == 200
    assert r.json()["user"]["id"] == str(user.id)


@pytest.mark.parametrize("lookalike", ["al\u0131ce@example.com", "alice@example.com".upper()])
def test_an_address_only_finds_accounts_that_share_its_rate_limit(user, lookalike):
    # Regression: Postgres matches a dotless i to "i" when ignoring case, but the
    # limits count it as another address. SQLite doesn't, so stand in for Postgres.
    everyone = User.objects.all()
    with patch.object(type(User.objects), "filter", return_value=everyone):
        if lookalike.lower() == user.email.lower():
            assert User.objects.get_by_natural_key(lookalike) == user
        else:
            with pytest.raises(User.DoesNotExist):
                User.objects.get_by_natural_key(lookalike)


def test_login_uses_the_exact_address_when_a_case_variant_exists(anon_api, user):
    # Such pairs can remain from before signup refused them.
    variant = User.objects.create_user(email="ALICE@example.com", password="variantpass!")
    for account, password in ((user, "alicepass!"), (variant, "variantpass!")):
        r = _login(anon_api, account, password)
        assert r.status_code == 200
        assert r.json()["user"]["id"] == str(account.id)


def test_simultaneous_signups_for_one_address_conflict(anon_api, user):
    # Both passed the lookup before either was saved: the constraint decides.
    with patch("apps.users.services.find_user_by_email", return_value=None):
        r = anon_api.post("/auth/signup", {"email": user.email, "password": "longenough"})
    assert r.status_code == 409


def test_reset_goes_to_the_exact_address_when_a_case_variant_exists(anon_api, user):
    # Such pairs can remain from before signup refused them.
    variant = User.objects.create_user(email="ALICE@example.com", password="variantpass!")
    for account in (user, variant):
        anon_api.post("/auth/password-reset/request", {"email": account.email})
        assert mail.outbox[-1].to == [account.email]


def test_account_without_a_password_gets_in_through_a_reset(anon_api):
    # Accounts made by the former Auth0 login have no usable password. Proving
    # they own the address is how they get one.
    user = User(email="former-auth0@example.com")
    user.set_unusable_password()
    user.save()
    assert _login(anon_api, user, "").status_code == 401

    anon_api.post("/auth/password-reset/request", {"email": user.email})
    token = mail.outbox[0].body.split("token=")[1].split()[0]
    assert _reset(anon_api, token).status_code == 204
    assert _login(anon_api, user, NEW_PASSWORD).status_code == 200
