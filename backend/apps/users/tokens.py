from django.core.signing import TimestampSigner, BadSignature, SignatureExpired
from django.utils.crypto import constant_time_compare

from .models import User

_SIGNER = TimestampSigner(salt="password-reset")
_MAX_AGE_SECONDS = 3600  # 1 hour

# JWT claim tying a session to the password it was issued under.
SESSION_CLAIM = "pwd"


def password_fingerprint(user: User) -> str:
    """Changes whenever the password does, and reveals nothing about it (it's
    a keyed hash). Tokens that carry it die with the password."""
    return user.get_session_auth_hash()[:32]


def matches_password(user: User, fingerprint) -> bool:
    return isinstance(fingerprint, str) and constant_time_compare(
        fingerprint, password_fingerprint(user)
    )


def make_reset_token(user: User) -> str:
    return _SIGNER.sign(f"{user.id}.{password_fingerprint(user)}")


def parse_reset_token(token: str) -> User:
    """The active user a reset token was issued to. The fingerprint makes it
    single-use: resetting the password, or changing it any other way, voids it."""
    try:
        user_id, _, fingerprint = _SIGNER.unsign(token, max_age=_MAX_AGE_SECONDS).partition(".")
    except (BadSignature, SignatureExpired) as e:
        raise ValueError("Invalid or expired token") from e
    user = User.objects.filter(id=user_id, is_active=True).first()
    if user is None or not matches_password(user, fingerprint):
        raise ValueError("Invalid or expired token")
    return user
