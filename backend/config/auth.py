from ninja_jwt.authentication import JWTAuth as BaseJWTAuth
from ninja_jwt.exceptions import AuthenticationFailed

from apps.users.tokens import SESSION_CLAIM, matches_password


class JWTAuth(BaseJWTAuth):
    """Bearer access tokens, refused once the password they were issued under
    has changed, so a password reset signs out whoever else was in."""

    def get_user(self, validated_token):
        user = super().get_user(validated_token)
        # A token without the claim is refused too: issue_tokens always adds it.
        if not matches_password(user, validated_token.get(SESSION_CLAIM)):
            raise AuthenticationFailed("Session has ended")
        return user


__all__ = ["JWTAuth"]
