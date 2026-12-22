"""Property-based fuzzing of the whole API, driven by its OpenAPI schema.

Schemathesis generates requests for every operation in `backend/openapi.json`
(valid ones, near misses and garbage) and sends them to the WSGI app in
process. Whatever the input, the API must

* never answer 5xx, or take longer than MAX_SECONDS to answer;
* answer with the content type and body the schema documents.

New endpoints are covered as soon as they're registered. Gemini is stubbed;
nothing here leaves the machine.

Runs are reproducible. `--hypothesis-seed` in pyproject.toml's addopts fixes the
seed, and FUZZ_EXAMPLES sets how many requests each operation gets. The nightly
job passes its own of both:

    FUZZ_EXAMPLES=300 uv run pytest --hypothesis-seed=1234 \\
        apps/common/tests/test_api_fuzz.py

A failure prints the request as a `curl` command. Fix the bug, and pin the input
in test_fuzz_regressions.py.
"""

import os
import uuid
from decimal import Decimal

import pytest
import schemathesis
from django.test import Client
from hypothesis import HealthCheck, Phase, given, settings
from hypothesis import strategies as st
from ninja_jwt.tokens import AccessToken
from schemathesis.checks import (
    content_type_conformance,
    not_a_server_error,
    response_schema_conformance,
)
from schemathesis.config import SchemathesisConfig

from apps.common.openapi import PATH_PREFIX
from apps.users.models import User
from config.api import api as ninja_api
from config.wsgi import application
from conftest import JsonApi

EXAMPLES = int(os.environ.get("FUZZ_EXAMPLES", "25"))
MAX_SECONDS = 10

# Not status_code_conformance: the shared error statuses (401, 404, 422, ...)
# aren't in the schema. test_error_envelopes.py pins their bodies.
CHECKS = [not_a_server_error, response_schema_conformance, content_type_conformance]

schema = schemathesis.openapi.from_dict(
    ninja_api.get_openapi_schema(path_prefix=PATH_PREFIX),
    # Made-up tokens would spend a quarter of the requests on 401s, which
    # test_api_contract.py covers.
    config=SchemathesisConfig.from_dict({"generation": {"with-security-parameters": False}}),
    # On its way out, and it can call a third party. Matching nothing is fine.
).exclude(path="/api/v1/auth/auth0")
schema.app = application

fuzz_settings = settings(
    max_examples=EXAMPLES,
    deadline=None,  # MAX_SECONDS is checked per request instead
    database=None,  # a replayed failure would make runs differ between machines
    phases=[Phase.explicit, Phase.generate, Phase.shrink],
    suppress_health_check=list(HealthCheck),
)


@pytest.fixture(autouse=True)
def _offline_and_fast(settings, monkeypatch):
    # The real hasher takes most of a second per signup.
    settings.PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]
    settings.ALLOWED_HOSTS = ["*"]
    monkeypatch.setattr(
        "apps.suggestions.services.call_gemini",
        lambda prompt: {"allocations": [], "reasoning": "stub"},
    )


class Resources:
    """One of every resource, owned by the test user, recreated once deleted.

    Generated ids never exist, so without these the fuzzer would only ever see
    404s from any route that takes an id."""

    def __init__(self, make):
        self._make = make
        self._ids = None

    def ids(self) -> dict:
        if self._ids is None:
            make = self._make
            account, category = make.account()["id"], make.category()["id"]
            goal = make.goal()["id"]
            self._ids = {
                "account_id": account,
                "category_id": category,
                "budget_category_id": category,
                "goal_id": goal,
                "sid": (subgoal := make.subgoal(goal)["id"]),
                "sub_goal_id": subgoal,
                "subgoal_id": subgoal,
                "expense_id": make.expense(category, account_id=account)["id"],
                "extra_id": make.extra_income(account_id=account)["id"],
                "source_id": make.income_source()["id"],
                "allocation_id": make.allocation(goal, account_id=account)["id"],
            }
            make.api.post(f"/goals/{goal}/accounts", {"account_id": account})
        return self._ids

    def put_into(self, params) -> None:
        """Points every id in `params` (path, query or JSON body) at a real record."""
        if isinstance(params, dict):
            params.update({k: v for k, v in self.ids().items() if k in params})

    def forget(self) -> None:
        self._ids = None


@pytest.fixture
def resources(make) -> Resources:
    return Resources(make)


_attempted, _succeeded = set(), set()


def _call(case, user):
    # A fresh token per call: a long run outlives one.
    response = case.call_and_validate(
        checks=CHECKS, headers={"Authorization": f"Bearer {AccessToken.for_user(user)}"}
    )
    assert response.elapsed < MAX_SECONDS, f"{case.operation.label} took {response.elapsed}s"
    _attempted.add(case.operation.label)
    if response.status_code < 300:
        _succeeded.add(case.operation.label)
    return response


@schema.given(existing=st.booleans())
@schema.parametrize()
@fuzz_settings
def test_no_request_breaks_the_api(user, resources, case, existing):
    if existing:
        resources.put_into(case.path_parameters)
        resources.put_into(case.query)
        resources.put_into(case.body)
    response = _call(case, user)
    if case.method == "DELETE" and response.status_code == 204:
        resources.forget()


def test_requests_got_past_the_front_door():
    """Guards against a setup mistake (a rejected token or Host header, say)
    turning every request into a 4xx, which the checks above would accept."""
    if len(_attempted) < len(list(schema.get_all_operations())):
        pytest.skip("needs a full run of test_no_request_breaks_the_api")
    assert len(_succeeded) > len(_attempted) / 2, sorted(_attempted - _succeeded)


# --- Sequences -------------------------------------------------------------------
#
# Schemathesis has stateful testing too, but it feeds earlier responses (random
# ids) into what it generates next, so its runs can't be repeated from a seed.
# Here a sequence is generated up front and refers to records by position.

MONEY = st.decimals(min_value=0, max_value=Decimal("9999999999.99"), places=2).map(str)
DATES = st.dates().map(str)
TEXT = st.text(max_size=20)
NAMES = st.text(min_size=1, max_size=20)
PICK = st.integers(min_value=0, max_value=3)

KINDS = {
    "account": "/accounts",
    "category": "/budget/categories",
    "goal": "/goals",
    "expense": "/expenses",
    "extra": "/income/extra",
    "allocation": "/allocations",
}

# Bodies, with a record's position standing in for its id.
CREATE = {
    "account": {"name": NAMES, "balance": MONEY},
    "category": {
        "name": NAMES,
        "limit_amount": MONEY,
        "category_type": st.sampled_from(["expense", "income"]),
    },
    "goal": {
        "name": NAMES,
        "target_amount": MONEY,
        "type": st.sampled_from(["short_term", "long_term"]),
        "target_date": st.none() | DATES,
    },
    "expense": {
        "budget_category_id": PICK,
        "account_id": st.none() | PICK | PICK,
        "amount": MONEY,
        "date": DATES,
        "description": TEXT,
    },
    "extra": {
        "budget_category_id": st.none() | PICK,
        "account_id": st.none() | PICK | PICK,
        "amount": MONEY,
        "date_received": DATES,
        "description": TEXT,
    },
    "allocation": {"goal_id": PICK, "account_id": st.none() | PICK | PICK, "amount": MONEY},
}
REFERENCES = {"account_id": "account", "budget_category_id": "category", "goal_id": "goal"}
# Setting these directly would (rightly) break the sums checked below.
NOT_PATCHED = {"account": {"balance"}, "category": {"category_type"}}


def _steps():
    options = []
    for kind, body in CREATE.items():
        create = st.tuples(st.just("create"), st.just(kind), PICK, st.fixed_dictionaries(body))
        optional = {k: v for k, v in body.items() if k not in NOT_PATCHED.get(kind, ())}
        patch = st.fixed_dictionaries({}, optional=optional)
        options += [
            create,
            create,  # twice, so that sequences build up more than they delete
            st.tuples(st.just("patch"), st.just(kind), PICK, patch),
            st.tuples(st.just("delete"), st.just(kind), PICK, st.just({})),
        ]
    options.append(st.tuples(st.just("link"), st.just("goal"), PICK, st.just({"account_id": 0})))
    return st.lists(st.one_of(options), min_size=15, max_size=40)


class Sequence:
    """Runs steps against the API as a new user, keeping track of what exists."""

    # So that most steps have something to refer to from the start.
    OPENING = [
        ("create", "account", 0, {"name": "A", "balance": "100.00"}),
        ("create", "account", 0, {"name": "B", "balance": "0.00"}),
        ("create", "category", 0, {"name": "Out", "limit_amount": "1", "category_type": "expense"}),
        ("create", "category", 0, {"name": "In", "limit_amount": "1", "category_type": "income"}),
        ("create", "goal", 0, {"name": "G", "target_amount": "100.00", "type": "short_term"}),
    ]

    def __init__(self):
        # A new user per example, so examples don't see each other's records.
        user = User.objects.create(email=f"{uuid.uuid4()}@example.com")
        self.api = JsonApi(Client(HTTP_AUTHORIZATION=f"Bearer {AccessToken.for_user(user)}"), user)
        self.ids = {kind: [] for kind in KINDS}
        self.opening_balance = {}
        for step in self.OPENING:
            self.run(step)

    def records(self, kind) -> list[dict]:
        response = self.api.get(KINDS[kind])
        assert response.status_code == 200, f"{kind}: {response.content!r}"
        return response.json()

    def run(self, step) -> None:
        action, kind, index, body = step
        body = dict(body)
        for field, target in REFERENCES.items():
            if isinstance(position := body.get(field), int):
                if not self.ids[target]:
                    return  # nothing to refer to
                body[field] = self.ids[target][position % len(self.ids[target])]
        if action != "create":
            if not self.ids[kind]:
                return
            path = f"{KINDS[kind]}/{self.ids[kind][index % len(self.ids[kind])]}"

        if action == "create":
            response = self.api.post(KINDS[kind], body)
        elif action == "patch":
            response = self.api.patch(path, body)
        elif action == "delete":
            response = self.api.delete(path)
        else:
            response = self.api.post(f"{path}/accounts", body)
        assert response.status_code in (200, 201, 204), (
            f"{response.status_code}: {response.content!r}"
        )

        if action == "create":
            created = response.json()
            self.ids[kind].append(created["id"])
            if kind == "account":
                self.opening_balance[created["id"]] = Decimal(created["balance"])
        elif action == "delete":
            # Deleting a goal or category takes its children with it.
            for k, ids in self.ids.items():
                left = {r["id"] for r in self.records(k)}
                self.ids[k] = [i for i in ids if i in left]


def _total(records, field, record_id) -> Decimal:
    return sum((Decimal(r["amount"]) for r in records if r[field] == record_id), Decimal(0))


@pytest.mark.django_db
@fuzz_settings
@given(steps=_steps())
def test_no_sequence_of_changes_breaks_the_api_or_the_books(steps):
    """Creates, changes, links and deletes records in odd orders. Every step
    must succeed, and balances must still add up at the end."""
    sequence = Sequence()
    for step in steps:
        sequence.run(step)

    books = {kind: sequence.records(kind) for kind in KINDS}
    assert sequence.api.get("/dashboard/summary").status_code == 200
    for account in books["account"]:
        expected = (
            sequence.opening_balance[account["id"]]
            + _total(books["extra"], "account_id", account["id"])
            - _total(books["expense"], "account_id", account["id"])
            - _total(books["allocation"], "account_id", account["id"])
        )
        assert Decimal(account["balance"]) == expected
    for category in books["category"]:
        spent = _total(books["expense"], "budget_category_id", category["id"])
        received = _total(books["extra"], "budget_category_id", category["id"])
        sign = 1 if category["category_type"] == "expense" else -1
        assert Decimal(category["spent_amount"]) == sign * (spent - received)
