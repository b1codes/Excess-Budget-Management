import logging

from django.conf import settings
from django.core.mail import send_mail
from django.db import IntegrityError, transaction
from django.contrib.auth import authenticate as django_authenticate
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from ninja_jwt.tokens import RefreshToken
from ninja_jwt.exceptions import TokenError
from .models import User, Profile
from apps.common.exceptions import AppError, AuthError, ConflictError, UpstreamError
from apps.common.throttling import enforce, record, refuse_if_blocked
from .tokens import (
    SESSION_CLAIM,
    make_reset_token,
    matches_password,
    parse_reset_token,
    password_fingerprint,
)

logger = logging.getLogger(__name__)


def find_user_by_email(email: str) -> User | None:
    """The account for an address, ignoring case (mail providers do too).

    Accounts that differ only by case may exist from before signup refused
    them, so an exact match wins.
    """
    matches = list(User.objects.filter(email__iexact=email).order_by("date_joined"))
    return next((u for u in matches if u.email == email), matches[0] if matches else None)


def check_password_strength(password: str, user: User) -> None:
    """Apply AUTH_PASSWORD_VALIDATORS, which Django only runs in its own forms."""
    try:
        validate_password(password, user)
    except ValidationError as e:
        raise AppError(" ".join(e.messages), code="weak_password") from e


@transaction.atomic
def create_user(email: str, password: str) -> User:
    check_password_strength(password, User(email=email))
    # The unique constraint is case-sensitive, but the same address in another
    # case is the same mailbox, and would make password resets ambiguous.
    if find_user_by_email(email):
        raise ConflictError("A user with this email already exists.")
    try:
        user = User.objects.create_user(email=email, password=password)
    except IntegrityError as e:
        raise ConflictError("A user with this email already exists.") from e
    Profile.objects.create(user=user)
    return user


def issue_tokens(user: User) -> dict:
    refresh = RefreshToken.for_user(user)
    # Copied to the access token too.
    refresh[SESSION_CLAIM] = password_fingerprint(user)
    return {"access": str(refresh.access_token), "refresh": str(refresh)}


def to_user_out(user: User) -> dict:
    profile = getattr(user, "profile", None)
    return {
        "id": str(user.id),
        "email": user.email,
        "full_name": profile.full_name if profile else "",
        "avatar_url": profile.avatar_url if profile else "",
        "default_savings_ratio": float(profile.default_savings_ratio) if profile else 0.5,
        "date_joined": user.date_joined,
    }


def authenticate_user(email: str, password: str) -> User:
    # Per account as well as per IP (see the endpoint), against guessing spread
    # over many addresses. Only failures count, so normal use never gets near it,
    # and unknown emails count the same as known ones.
    refuse_if_blocked("login_account", email.lower())
    user = django_authenticate(username=email, password=password)
    if user is None:
        record("login_account", email.lower())
        raise AuthError("Invalid email or password.")
    return user


def refresh_tokens(refresh_token_str: str) -> dict:
    try:
        token = RefreshToken(refresh_token_str)
    except TokenError as e:
        raise AuthError("Invalid or expired refresh token.") from e
    user = User.objects.filter(id=token["user_id"], is_active=True).first()
    if user is None or not matches_password(user, token.get(SESSION_CLAIM)):
        raise AuthError("Invalid or expired refresh token.")
    return issue_tokens(user)


def request_password_reset(email: str) -> None:
    # Before the lookup, so a 429 doesn't reveal whether the account exists.
    enforce("password_reset_account", email.lower())
    user = find_user_by_email(email)
    if user is None or not user.is_active:
        return  # silent success — don't leak account existence
    token = make_reset_token(user)
    link = settings.PASSWORD_RESET_URL_TEMPLATE.format(token=token)
    send_mail(
        subject="Reset your Excess Budget password",
        message=f"Open this link to set a new password:\n\n{link}\n\nLink expires in 1 hour.",
        from_email=settings.DEFAULT_FROM_EMAIL,
        recipient_list=[user.email],
    )


def confirm_password_reset(token: str, new_password: str) -> None:
    try:
        user = parse_reset_token(token)
    except ValueError as e:
        raise AuthError("Invalid or expired reset token.") from e
    check_password_strength(new_password, user)
    user.set_password(new_password)
    user.save(update_fields=["password"])


def _decode_mock_token(token: str) -> dict | None:
    """The claims of an unsigned token from the app's mock sign-in sheet, or
    None if this isn't one, or if mock tokens aren't allowed here.

    Needs both the opt-in and DEBUG, so a stray environment variable can't open
    a production server. Signed tokens always go through real verification.
    """
    import jwt

    if not (settings.AUTH0_ALLOW_MOCK_TOKENS and settings.DEBUG):
        return None
    if jwt.get_unverified_header(token).get("alg") != "none":
        return None
    return jwt.decode(token, options={"verify_signature": False})


def _verify_auth0_token(token: str) -> dict:
    import jwt

    domain, audience = settings.AUTH0_DOMAIN, settings.AUTH0_AUDIENCE
    try:
        claims = _decode_mock_token(token)
        if claims is not None:
            return claims
        if not domain or not audience:
            # Without a tenant there is no key to check against. Never fall
            # back to trusting the token.
            raise AuthError("Auth0 login is not available.")
        signing_key = jwt.PyJWKClient(
            f"https://{domain}/.well-known/jwks.json"
        ).get_signing_key_from_jwt(token)
        return jwt.decode(
            token,
            signing_key.key,
            algorithms=["RS256"],
            audience=audience,
            issuer=f"https://{domain}/",
            options={"require": ["exp", "aud", "iss"]},
        )
    except jwt.PyJWKClientConnectionError as e:
        logger.error("Could not fetch Auth0's signing keys: %s", e)
        raise UpstreamError("Auth0 is unavailable. Please try again.") from e
    except jwt.PyJWTError as e:
        # The reason (wrong audience, unknown key, ...) helps whoever is
        # forging tokens, so it's logged and not returned.
        logger.warning("Rejected an Auth0 token: %s", e)
        raise AuthError("Invalid Auth0 token.") from e


def authenticate_auth0_token(token: str) -> User:
    payload = _verify_auth0_token(token)

    email = payload.get("email")
    if not email or not isinstance(email, str):
        raise AuthError("Auth0 token does not contain an email address.")
    # The email is what links an Auth0 identity to an account, and anyone can
    # sign up to Auth0 with someone else's address. Required for new accounts
    # too: otherwise a stranger could claim an address before its owner signs
    # up, and an honest user would get in once, then be locked out by this same
    # check on their second login.
    if payload.get("email_verified") is not True:
        raise AuthError("Verify your email address with Auth0, then sign in again.")

    name = payload.get("name") or payload.get("nickname") or ""
    picture = payload.get("picture") or ""

    with transaction.atomic():
        user = find_user_by_email(email)
        if user is None:
            user = User(email=User.objects.normalize_email(email))
            user.set_unusable_password()
            user.save()
            Profile.objects.create(user=user, full_name=name, avatar_url=picture)
        elif not user.is_active:
            raise AuthError("Invalid Auth0 token.")
        else:
            profile, _ = Profile.objects.get_or_create(user=user)
            updated = False
            if not profile.full_name and name:
                profile.full_name = name
                updated = True
            if not profile.avatar_url and picture:
                profile.avatar_url = picture
                updated = True
            if updated:
                profile.save()

    return user
