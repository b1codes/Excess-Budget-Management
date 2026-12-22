import math


class AppError(Exception):
    status_code = 400
    code = "app_error"

    def __init__(
        self,
        message: str = "",
        details=None,
        code: str | None = None,
        status_code: int | None = None,
    ):
        self.message = message or self.code
        self.details = details
        if code is not None:
            self.code = code
        if status_code is not None:
            self.status_code = status_code
        super().__init__(self.message)


class AuthError(AppError):
    status_code = 401
    code = "auth_error"


class PermissionError(AppError):
    status_code = 403
    code = "forbidden"


class NotFoundError(AppError):
    status_code = 404
    code = "not_found"


class ConflictError(AppError):
    status_code = 409
    code = "conflict"


class UpstreamError(AppError):
    status_code = 502
    code = "upstream_error"


class RateLimitedError(AppError):
    status_code = 429
    code = "rate_limited"

    def __init__(self, retry_after: int):
        self.retry_after = retry_after
        count, unit = (
            (retry_after, "second") if retry_after < 60 else (math.ceil(retry_after / 60), "minute")
        )
        wait = f"{count} {unit}{'' if count == 1 else 's'}"
        # In the body too: browsers hide Retry-After from cross-origin scripts.
        super().__init__(
            f"Too many attempts. Please try again in {wait}.",
            details={"retry_after": retry_after},
        )
