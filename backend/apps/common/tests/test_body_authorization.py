"""Ownership of ids inside request bodies and query strings, and mass assignment.

test_api_contract.py covers ids in paths. These tests read the OpenAPI schema,
so a new endpoint, or a new `*_id` field on an old one, is covered as soon as
it exists; a field they don't recognise fails until it's added to
`_one_of_everything`.
"""

import re
import uuid

import pytest

from apps.common.firestore import get_client
from apps.common.tests.test_api_contract import PREFIX, PUBLIC_ROUTES, _call, _resolve, _snapshot
from apps.users.models import User
from config.api import api as ninja_api

pytestmark = pytest.mark.django_db

SCHEMA = ninja_api.get_openapi_schema(path_prefix=PREFIX)


# --- Reading the schema ---------------------------------------------------------


def _deref(node: dict) -> dict:
    if "$ref" in node:
        return SCHEMA["components"]["schemas"][node["$ref"].rsplit("/", 1)[1]]
    return node


def _variants(node: dict) -> list[dict]:
    return [_deref(v) for v in node.get("anyOf", [node])]


def _is_uuid(node: dict) -> bool:
    return any(v.get("format") == "uuid" for v in _variants(node))


def _operations():
    for path, operations in SCHEMA["paths"].items():
        for method, operation in operations.items():
            yield method.upper(), path, operation


def _properties(operation: dict) -> dict:
    content = operation.get("requestBody", {}).get("content", {})
    return _deref(content["application/json"]["schema"])["properties"] if content else {}


BODIES = {(m, p): _properties(op) for m, p, op in _operations() if _properties(op)}
SECURED_BODIES = {route: props for route, props in BODIES.items() if route not in PUBLIC_ROUTES}
BODY_IDS = sorted(
    (method, path, name)
    for (method, path), props in BODIES.items()
    for name, node in props.items()
    if _is_uuid(node)
)
QUERY_IDS = sorted(
    (method, path, param["name"])
    for method, path, op in _operations()
    for param in op.get("parameters", [])
    if param["in"] == "query" and param["name"].endswith("_id")
)


def _example(name: str, node: dict, own: dict):
    """A valid value for one property."""
    if _is_uuid(node):
        return own[name]
    kind = _variants(node)[0]
    if "enum" in kind:
        return kind["enum"][0]
    if kind.get("format") == "date":
        return "2026-01-15"
    if any(v.get("type") == "number" for v in _variants(node)):
        return "1.00"
    return {"string": "changed", "integer": 1}[kind["type"]]


def _body(props: dict, own: dict) -> dict:
    return {name: _example(name, node, own) for name, node in props.items()}


# --- Two users with one of everything -------------------------------------------


def _one_of_everything(make) -> dict:
    account = make.account()["id"]
    category = make.category()["id"]
    goal = make.goal()["id"]
    subgoal = make.subgoal(goal)["id"]
    make.api.post(f"/goals/{goal}/accounts", {"account_id": account})
    return {
        "account_id": account,
        "category_id": category,
        "budget_category_id": category,
        "goal_id": goal,
        "sid": subgoal,
        "sub_goal_id": subgoal,
        "subgoal_id": subgoal,
        "expense_id": make.expense(category, account_id=account)["id"],
        "extra_id": make.extra_income(account_id=account, budget_category_id=category)["id"],
        "source_id": make.income_source()["id"],
        "allocation_id": make.allocation(goal, account_id=account, sub_goal_id=subgoal)["id"],
    }


@pytest.fixture
def victims(make):
    return _one_of_everything(make)


@pytest.fixture
def own(make, other_api):
    """The attacker's own resources, valid in every field but the one under test."""
    return _one_of_everything(make.as_(other_api))


def test_the_schema_yields_cases():
    # Guards against a schema change that quietly empties the lists.
    assert len(BODY_IDS) >= 13
    assert len(QUERY_IDS) >= 5
    assert len(SECURED_BODIES) >= 18


# --- Someone else's id ----------------------------------------------------------


@pytest.mark.parametrize("method,path,field", BODY_IDS)
def test_another_users_id_in_the_body_is_not_found(
    api, other_api, victims, own, method, path, field
):
    before = _snapshot(api), _snapshot(other_api)
    body = {**_body(BODIES[method, path], own), field: victims[field]}

    r = _call(other_api.client, method, _resolve(path, own), body)

    assert r.status_code == 404, f"{r.status_code}: {r.content!r}"
    assert r.json()["error"]["code"] == "not_found"
    # Neither side changed: a check that ran after the first write would show here.
    assert (_snapshot(api), _snapshot(other_api)) == before


@pytest.mark.parametrize("method,path,field", BODY_IDS)
def test_the_same_request_with_own_ids_succeeds(other_api, own, method, path, field):
    # Proves the 404 above is about the id, not a body that could never work.
    r = _call(other_api.client, method, _resolve(path, own), _body(BODIES[method, path], own))
    assert r.status_code in (200, 201), f"{r.status_code}: {r.content!r}"


@pytest.mark.parametrize("method,path,param", QUERY_IDS)
def test_filtering_by_another_users_id_reveals_nothing(
    other_api, victims, own, method, path, param
):
    assert method == "GET"
    theirs = other_api.get(path, {param: victims[param]})
    assert theirs.status_code == 200 and theirs.json() == []
    assert len(other_api.get(path, {param: own[param]}).json()) >= 1


# Regression: ids Firestore can't hold were passed to it anyway, and its error
# became a 500. Found by the DAST scan.
@pytest.mark.parametrize("bad", ["x" * 2000, "__reserved__", "not-a-uuid"], ids=lambda v: v[:12])
@pytest.mark.parametrize("method,path,param", QUERY_IDS)
def test_malformed_filter_is_a_validation_error(api, method, path, param, bad):
    assert api.get(path, {param: bad}).status_code == 422


@pytest.mark.parametrize("bad", ["x" * 2000, "__reserved__"], ids=lambda v: v[:12])
@pytest.mark.parametrize("path", ["/accounts", "/budget/categories", "/goals", "/expenses"])
def test_malformed_id_in_the_path_is_not_found(api, path, bad):
    assert api.get(f"{path}/{bad}").status_code == 404


# --- Mass assignment ------------------------------------------------------------


def _owners() -> dict:
    """Who owns every stored document, straight from Firestore. Per-user
    documents (overtime settings) have the owner as their id instead."""
    return {
        f"{collection.id}/{doc.id}": doc.to_dict().get("user_id", doc.id)
        for collection in get_client().collections()
        for doc in collection.stream()
    }


def _forbidden_fields(victim: User, victims: dict) -> dict:
    return {
        "id": victims["account_id"],
        "user_id": str(victim.id),
        "user": str(victim.id),
        "created_at": "2001-01-01T00:00:00Z",
        "updated_at": "2001-01-01T00:00:00Z",
        "date_joined": "2001-01-01T00:00:00Z",
        "spent_amount": "666.00",
        "current_amount": "666.00",
        "email": "hijacked@example.com",
        "password": "hijacked-password",
        "is_staff": True,
        "is_superuser": True,
        "is_active": False,
    }


def _assert_no_privileges(user: User, email: str, password: str):
    user.refresh_from_db()
    assert (user.email, user.is_active) == (email, True)
    assert not user.is_staff and not user.is_superuser
    assert user.check_password(password)


# Excluded: it calls Gemini, and its one field is only ever read.
WRITES = sorted(set(SECURED_BODIES) - {("POST", "/api/v1/suggestions/generate")})


@pytest.mark.parametrize("method,path", WRITES)
def test_fields_outside_the_schema_are_ignored(
    api, other_api, user, other_user, victims, own, method, path
):
    props = SECURED_BODIES[method, path]
    extra = {k: v for k, v in _forbidden_fields(user, victims).items() if k not in props}
    before, owners = _snapshot(api), _owners()

    r = _call(other_api.client, method, _resolve(path, own), {**_body(props, own), **extra})

    assert r.status_code in (200, 201), f"{r.status_code}: {r.content!r}"
    assert "666.00" not in r.content.decode() and "2001-01-01" not in r.content.decode()
    assert r.json().get("id") != extra["id"]
    # Nothing changed hands, and everything new belongs to the caller.
    after = _owners()
    assert {k: after[k] for k in owners} == owners
    assert {owner for k, owner in after.items() if k not in owners} <= {str(other_user.id)}
    assert _snapshot(api) == before
    _assert_no_privileges(other_user, "bob@example.com", "bobpass!!")


def test_signup_cannot_set_privileges(anon_api):
    chosen = str(uuid.uuid4())
    r = anon_api.post(
        "/auth/signup",
        {
            "email": "new@example.com",
            "password": "longenough",
            "id": chosen,
            "is_staff": True,
            "is_superuser": True,
            "is_active": False,
        },
    )
    assert r.status_code == 201
    user = User.objects.get(email="new@example.com")
    assert str(user.id) != chosen
    _assert_no_privileges(user, "new@example.com", "longenough")


def test_responses_never_include_the_owner_or_credentials(api, victims):
    for body in [*_snapshot(api).values(), api.get("/auth/me").json()]:
        assert not re.search(r"user_id|password|is_staff|is_superuser", str(body))
