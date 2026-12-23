from django.conf import settings
from django.core.mail import send_mail
from django.db import IntegrityError, transaction
from django.contrib.auth import authenticate as django_authenticate
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from ninja_jwt.tokens import RefreshToken
from ninja_jwt.exceptions import TokenError
from .models import User, Profile
from apps.common.exceptions import AppError, AuthError, ConflictError
from apps.common.throttling import enforce, record, refuse_if_blocked
from .tokens import (
    SESSION_CLAIM,
    make_reset_token,
    matches_password,
    parse_reset_token,
    password_fingerprint,
)


def find_user_by_email(email: str) -> User | None:
    """The account for an address, found the same way as when logging in."""
    try:
        return User.objects.get_by_natural_key(email)
    except User.DoesNotExist:
        return None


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


def authenticate_user(email: str, password: str, *, ip: str) -> User:
    # Per account as well as per IP (see the endpoint). One address is stopped
    # early, without locking out the owner at another; the higher limit for the
    # whole account is against guessing spread over many addresses. Only failures
    # count, and unknown emails count the same as known ones.
    account = email.lower()
    limits = [("login_account_ip", f"{account}|{ip}"), ("login_account", account)]
    for scope, ident in limits:
        refuse_if_blocked(scope, ident)
    user = django_authenticate(username=email, password=password)
    if user is None:
        for scope, ident in limits:
            record(scope, ident)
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
