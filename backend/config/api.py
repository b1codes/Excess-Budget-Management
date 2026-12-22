from ninja import NinjaAPI, Schema
from ninja.errors import Throttled

api = NinjaAPI(
    title="Excess Budget API",
    version="1.0.0",
    description="Django backend replacing Supabase for Excess Budget Management.",
)

from apps.common.exceptions import AppError, RateLimitedError  # noqa: E402


@api.exception_handler(AppError)
def handle_app_error(request, exc: AppError):
    response = api.create_response(
        request,
        {"error": {"code": exc.code, "message": exc.message, "details": exc.details}},
        status=exc.status_code,
    )
    if isinstance(exc, RateLimitedError):
        response["Retry-After"] = str(exc.retry_after)
    return response


@api.exception_handler(Throttled)
def handle_throttled(request, exc: Throttled):
    return handle_app_error(request, RateLimitedError(exc.wait))


from apps.users.api import router as users_router  # noqa: E402

api.add_router("/auth", users_router)

from apps.accounts.api import router as accounts_router  # noqa: E402

api.add_router("/accounts", accounts_router)

from apps.income.api import router as income_router  # noqa: E402

api.add_router("/income", income_router)

from apps.budget.api import router as budget_router  # noqa: E402

api.add_router("/budget", budget_router)

from apps.goals.api import router as goals_router  # noqa: E402

api.add_router("/goals", goals_router)

from apps.expenses.api import router as expenses_router  # noqa: E402

api.add_router("/expenses", expenses_router)

from apps.allocations.api import router as allocations_router  # noqa: E402

api.add_router("/allocations", allocations_router)

from apps.suggestions.api import router as suggestions_router  # noqa: E402

api.add_router("/suggestions", suggestions_router)

from apps.dashboard.api import router as dashboard_router  # noqa: E402

api.add_router("/dashboard", dashboard_router)


class HealthOut(Schema):
    status: str


@api.get("/health", response=HealthOut, tags=["meta"], summary="Health check", auth=None)
def health(request):
    return {"status": "ok"}
