"""What each endpoint may cost: Firestore reads, writes and round trips, and SQL.

Every operation is run against a small account and a larger one, and must cost
exactly what BUDGETS says. A cost that depends on how much data there is has to
be written down as such, with `N`, so an N+1 can't slip in unnoticed.

Reads are what Firestore bills for, and round trips are what users wait for.
A failure lists where the cost came from. Then:

* more than the budget: usually a read inside a loop. Fetch the documents
  together (`get_all`, or one query) or use what is already loaded. Raise the
  budget only when the endpoint really needs more.
* less than the budget: lower it, so that the improvement can't be lost.
* a new endpoint: add it to BUDGETS. test_every_operation_has_a_budget says so.

Rate limits are off in tests. In production, each limited endpoint also makes a
few SQL queries to count attempts.
"""

import re
from dataclasses import dataclass
from unittest import mock

import pytest
from django.test import Client

from apps.common.openapi import PATH_PREFIX
from apps.users.services import create_user, issue_tokens
from apps.users.tokens import make_reset_token
from config.api import api as ninja_api
from conftest import Factory, JsonApi

from .query_cost import measure_cost

SMALL, LARGE = 2, 5
PASSWORD = "correct horse battery"


@dataclass(frozen=True)
class Linear:
    """`fixed + per_item * N`"""

    fixed: int
    per_item: int = 0

    def __add__(self, other):
        return Linear(self.fixed + other, self.per_item)

    __radd__ = __add__

    def __sub__(self, other):
        return self + -other

    def __rmul__(self, factor):
        return Linear(self.fixed * factor, self.per_item * factor)

    def at(self, n: int) -> int:
        return self.fixed + self.per_item * n


# How many there are of whatever the endpoint handles. See build_world. Some
# totals are 2 * N - 1: N belong to the busy goal and one to each other goal.
N = Linear(0, 1)


@dataclass(frozen=True)
class Budget:
    reads: int | Linear = 0
    writes: int | Linear = 0
    calls: int | Linear = 0
    sql: int | Linear = 1  # looking up the token's user
    body: dict | None = None
    query: str = ""

    def at(self, n: int) -> dict[str, int]:
        limits = {name: getattr(self, name) for name in ("reads", "writes", "calls", "sql")}
        return {k: v.at(n) if isinstance(v, Linear) else v for k, v in limits.items()}


BUDGETS: dict[str, list[Budget]] = {
    "GET /health": [Budget(sql=0)],
    "POST /auth/signup": [Budget(sql=3, body={"email": "new-{email}", "password": PASSWORD})],
    "POST /auth/login": [Budget(sql=2, body={"email": "{email}", "password": PASSWORD})],
    "POST /auth/refresh": [Budget(body={"refresh": "{refresh_token}"})],
    "GET /auth/me": [Budget(sql=2)],
    "PATCH /auth/me": [Budget(sql=4, body={"full_name": "New name"})],
    "POST /auth/password-reset/request": [Budget(body={"email": "{email}"})],
    "POST /auth/password-reset/confirm": [
        Budget(sql=2, body={"token": "{reset_token}", "new_password": PASSWORD + "!"})
    ],
    "GET /accounts": [Budget(reads=N, calls=1)],
    "POST /accounts": [Budget(writes=1, calls=1, body={"name": "New"})],
    "GET /accounts/{account_id}": [Budget(reads=1, calls=1)],
    # Recomputes every goal linked to the account from all of that goal's accounts.
    "PATCH /accounts/{account_id}": [
        Budget(reads=1 + 5 * N, writes=1 + N, calls=7 + N, body={"balance": "5.00"})
    ],
    "DELETE /accounts/{account_id}": [Budget(reads=8 * N - 2, writes=1 + 5 * N, calls=9 + N)],
    "GET /budget/categories": [Budget(reads=N, calls=1)],
    "POST /budget/categories": [
        Budget(writes=1, calls=1, body={"name": "New", "limit_amount": "5.00"})
    ],
    "GET /budget/categories/{category_id}": [Budget(reads=1, calls=1)],
    "PATCH /budget/categories/{category_id}": [
        Budget(reads=2, writes=1, calls=3, body={"name": "New"})
    ],
    "DELETE /budget/categories/{category_id}": [Budget(reads=2 + 2 * N, writes=2 + 2 * N, calls=5)],
    "GET /income/sources": [Budget(reads=N, calls=1)],
    "POST /income/sources": [
        Budget(
            writes=1,
            calls=1,
            body={"name": "New", "expected_amount": "5.00", "frequency": "monthly"},
        )
    ],
    "GET /income/sources/{source_id}": [Budget(reads=1, calls=1)],
    "PATCH /income/sources/{source_id}": [Budget(reads=2, writes=1, calls=3, body={"name": "New"})],
    "DELETE /income/sources/{source_id}": [Budget(reads=1, writes=1, calls=2)],
    "GET /income/extra": [
        Budget(reads=N, calls=1),
        Budget(reads=N, calls=1, query="account_id={account_id}&budget_category_id={category_id}"),
    ],
    "POST /income/extra": [
        Budget(
            reads=4,
            writes=3,
            calls=7,
            body={
                "amount": "5.00",
                "date_received": "2026-01-15",
                "account_id": "{account_id}",
                "budget_category_id": "{category_id}",
            },
        )
    ],
    "GET /income/extra/{extra_id}": [Budget(reads=1, calls=1)],
    "PATCH /income/extra/{extra_id}": [
        Budget(
            reads=8,
            writes=5,
            calls=13,
            body={
                "amount": "5.00",
                "account_id": "{other_account_id}",
                "budget_category_id": "{other_category_id}",
            },
        )
    ],
    "DELETE /income/extra/{extra_id}": [Budget(reads=3, writes=3, calls=6)],
    "GET /income/overtime/settings": [Budget(reads=1, calls=1)],
    "PATCH /income/overtime/settings": [
        Budget(reads=2, writes=1, calls=3, body={"hourly_base_rate": "20.00"})
    ],
    "POST /income/overtime/projections": [
        Budget(
            reads=3,
            calls=3,
            body={"overtime_hours_per_week": "5", "goal_id": "{goal_id}", "subgoal_id": "{sid}"},
        )
    ],
    "GET /goals": [Budget(reads=5 * N - 2, calls=3)],
    "POST /goals": [Budget(writes=1, calls=1, body={"name": "New", "type": "short_term"})],
    "GET /goals/{goal_id}": [Budget(reads=1 + 2 * N, calls=3)],
    "PATCH /goals/{goal_id}": [Budget(reads=2 + 2 * N, writes=1, calls=5, body={"name": "New"})],
    "DELETE /goals/{goal_id}": [Budget(reads=2 + 3 * N, writes=2 + 3 * N, calls=6)],
    "GET /goals/{goal_id}/subgoals": [Budget(reads=1 + N, calls=2)],
    "POST /goals/{goal_id}/subgoals": [
        Budget(reads=3 + N, writes=2, calls=5, body={"name": "New", "target_amount": "5.00"})
    ],
    "PATCH /goals/{goal_id}/subgoals/{sid}": [
        Budget(reads=4 + N, writes=2, calls=7, body={"current_amount": "5.00"})
    ],
    "DELETE /goals/{goal_id}/subgoals/{sid}": [Budget(reads=2 + 2 * N, writes=2 + N, calls=7)],
    "POST /goals/{goal_id}/accounts": [
        Budget(reads=3 + 2 * N, writes=2, calls=7, body={"account_id": "{account_id}"})
    ],
    "DELETE /goals/{goal_id}/accounts/{account_id}": [Budget(reads=1 + 2 * N, writes=2, calls=7)],
    "GET /expenses": [
        Budget(reads=N, calls=1),
        Budget(reads=N, calls=1, query="account_id={account_id}&budget_category_id={category_id}"),
    ],
    "POST /expenses": [
        Budget(
            reads=4,
            writes=3,
            calls=7,
            body={
                "amount": "5.00",
                "date": "2026-01-15",
                "account_id": "{account_id}",
                "budget_category_id": "{category_id}",
            },
        )
    ],
    "GET /expenses/{expense_id}": [Budget(reads=1, calls=1)],
    "PATCH /expenses/{expense_id}": [
        Budget(
            reads=8,
            writes=5,
            calls=13,
            body={
                "amount": "5.00",
                "account_id": "{other_account_id}",
                "budget_category_id": "{other_category_id}",
            },
        )
    ],
    "DELETE /expenses/{expense_id}": [Budget(reads=3, writes=3, calls=6)],
    # Grows although the answer doesn't: it adds up the last 30 days.
    "GET /allocations/summary": [Budget(reads=3 * N - 1, calls=2)],
    "GET /allocations": [
        Budget(reads=2 * N - 1, calls=1),
        Budget(reads=N, calls=1, query="goal_id={goal_id}"),
    ],
    "POST /allocations": [
        Budget(
            reads=6 + N,
            writes=4,
            calls=11,
            body={
                "goal_id": "{goal_id}",
                "sub_goal_id": "{sid}",
                "account_id": "{account_id}",
                "amount": "5.00",
            },
        )
    ],
    "GET /allocations/{allocation_id}": [Budget(reads=1, calls=1)],
    "PATCH /allocations/{allocation_id}": [
        Budget(
            reads=8 + N,
            writes=6,
            calls=15,
            body={"amount": "5.00", "goal_id": "{other_goal_id}", "sub_goal_id": None},
        )
    ],
    "DELETE /allocations/{allocation_id}": [Budget(reads=4 + N, writes=4, calls=9)],
    "POST /suggestions/generate": [
        Budget(reads=8 * N - 3, writes=1, calls=6, sql=2, body={"excess_funds": "100.00"})
    ],
    # Grows although the answer doesn't: five totals, for which it reads every
    # account, goal and category. Firestore's sum() would need new indexes.
    "GET /dashboard/summary": [Budget(reads=3 * N, calls=3)],
}


def build_world(make: Factory, n: int) -> dict:
    """An account where everything there can be many of, there are `n` of.

    The first account, category and goal are the busy ones: the expenses, income
    and allocations all belong to them, the account is linked to every goal, and
    the goal to every account. Returns values for the {placeholders} in BUDGETS.
    """
    accounts = [make.account(balance="1000.00")["id"] for _ in range(n)]
    categories = [make.category()["id"] for _ in range(n)]
    goals = [make.goal()["id"] for _ in range(n)]
    subgoals = [make.subgoal(goals[0])["id"] for _ in range(n)]
    for goal in goals[1:]:
        make.subgoal(goal)
    for goal, account in {(goals[0], a) for a in accounts} | {(g, accounts[0]) for g in goals}:
        make._create(f"/goals/{goal}/accounts", {"account_id": account})
    busy = {"account_id": accounts[0], "budget_category_id": categories[0]}
    expenses = [make.expense(categories[0], account_id=accounts[0]) for _ in range(n)]
    extra = [make.extra_income(**busy) for _ in range(n)]
    allocations = [
        make.allocation(goals[0], sub_goal_id=subgoals[0], account_id=accounts[0]) for _ in range(n)
    ]
    for goal in goals[1:]:
        make.allocation(goal)
    sources = [make.income_source() for _ in range(n)]
    make.get("/income/overtime/settings")  # created on first use
    user = make.api.user
    return {
        "account_id": accounts[0],
        "other_account_id": accounts[1],
        "category_id": categories[0],
        "other_category_id": categories[1],
        "goal_id": goals[0],
        "other_goal_id": goals[1],
        "sid": subgoals[0],
        "expense_id": expenses[0]["id"],
        "extra_id": extra[0]["id"],
        "source_id": sources[0]["id"],
        "allocation_id": allocations[0]["id"],
        "email": user.email,
        "refresh_token": issue_tokens(user)["refresh"],
        "reset_token": make_reset_token(user),
    }


def _fill(value, world: dict):
    if isinstance(value, dict):
        return {k: _fill(v, world) for k, v in value.items()}
    if isinstance(value, str):
        return re.sub(r"\{(\w+)\}", lambda m: world[m.group(1)], value)
    return value


def _operations() -> list[str]:
    paths = ninja_api.get_openapi_schema(path_prefix=PATH_PREFIX)["paths"]
    return sorted(
        f"{method.upper()} {path.removeprefix(PATH_PREFIX.rstrip('/'))}"
        for path, operations in paths.items()
        for method in operations
    )


def test_every_operation_has_a_budget():
    operations = set(_operations())
    assert operations - set(BUDGETS) == set(), (
        "These endpoints have no budget. Add them to BUDGETS with Budget(), and "
        "test_costs_exactly_its_budget will print what they cost."
    )
    assert set(BUDGETS) - operations == set(), "These endpoints no longer exist."


CASES = [(name, budget) for name, budgets in BUDGETS.items() for budget in budgets]


@pytest.fixture
def large_and_small(db):
    """Two users with worlds of their own, so that one's data also shows up in
    the other's costs if a query forgets whose it is."""
    worlds = {}
    for n in (LARGE, SMALL):
        user = create_user(f"user{n}@example.com", PASSWORD)
        token = issue_tokens(user)["access"]
        api = JsonApi(Client(HTTP_AUTHORIZATION=f"Bearer {token}"), user)
        worlds[n] = (api, build_world(Factory(api), n))
    return worlds


@pytest.mark.parametrize("name,budget", CASES, ids=[f"{n}?{b.query}".rstrip("?") for n, b in CASES])
def test_costs_exactly_its_budget(large_and_small, name, budget):
    method, path = name.split()
    problems = []
    for n, (api, world) in sorted(large_and_small.items()):
        request = getattr(api, method.lower())
        url = _fill(path + (f"?{budget.query}" if budget.query else ""), world)
        args = [] if budget.body is None else [_fill(budget.body, world)]
        reply = {"allocations": [], "reasoning": "Stubbed."}
        with mock.patch("apps.suggestions.services.call_gemini", return_value=reply):
            with measure_cost() as cost:
                response = request(url, *args)
        assert response.status_code < 300, f"{name}: {response.status_code} {response.content!r}"

        limits = budget.at(n)
        actual = {key: getattr(cost, key) for key in limits}
        if actual != limits:
            problems.append(
                f"With N={n}, {name} cost {actual}\n"
                f"     its budget is {limits}. Documents and SQL:\n{cost.explain()}"
            )
    assert not problems, "\n\n".join(problems)
