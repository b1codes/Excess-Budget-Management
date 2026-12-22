from datetime import datetime
from typing import Annotated
from pydantic import AfterValidator, EmailStr, Field
from ninja import Schema


def _no_nul(value: str) -> str:
    if "\x00" in value:
        raise ValueError("must not contain null characters")
    return value


# Fits the profile's columns. Postgres refuses anything longer, or a NUL, with
# an error that SQLite (in tests) doesn't raise.
ProfileText = Annotated[str, Field(max_length=200), AfterValidator(_no_nul)]


class SignupIn(Schema):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)


class LoginIn(Schema):
    email: EmailStr
    password: str


class RefreshIn(Schema):
    refresh: str


class UserOut(Schema):
    id: str
    email: EmailStr
    full_name: str | None = None
    avatar_url: str | None = None
    default_savings_ratio: float
    date_joined: datetime


class MePatchIn(Schema):
    full_name: ProfileText | None = None
    avatar_url: ProfileText | None = None
    default_savings_ratio: float | None = Field(default=None, ge=0, le=1)


class TokenPairOut(Schema):
    access: str
    refresh: str


class AuthResultOut(Schema):
    user: UserOut
    access: str
    refresh: str


class PasswordResetRequestIn(Schema):
    email: EmailStr


class PasswordResetConfirmIn(Schema):
    token: str
    new_password: str = Field(min_length=8, max_length=128)
