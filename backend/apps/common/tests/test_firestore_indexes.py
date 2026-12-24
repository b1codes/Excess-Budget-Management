"""firestore.indexes.json against the queries the backend makes.

conftest.py enforces the indexes in every test (see firestore_indexes.py). These
tests check that the enforcement works, and that no declared index is unused.

Regression: every filtered list (expenses and extra income by account and/or
category, allocations by goal) sorts its results, but the indexes covered only
the filters. Each one would have been a 500 in production.
"""

import itertools

import pytest
from google.api_core.exceptions import FailedPrecondition
from google.cloud import firestore
from google.cloud.firestore_v1.base_query import FieldFilter

from apps.allocations.services import recent_allocation_summary
from apps.common.firestore import get_client

from .firestore_indexes import declared_indexes, describe, enforce_indexes, serves

DESC = firestore.Query.DESCENDING


def _where(query, *filters):
    for f in filters:
        query = query.where(filter=FieldFilter(*f))
    return query


def _filter_combinations(**filters):
    for n in range(len(filters) + 1):
        for names in itertools.combinations(filters, n):
            yield {name: filters[name] for name in names}


def test_declared_indexes_are_exactly_the_ones_the_api_needs(api, make, firestore_indexes):
    account, category = make.account()["id"], make.category()["id"]
    goals = [make.goal()["id"], make.goal(name="Second")["id"]]

    for path in (
        "/accounts",
        "/budget/categories",
        "/income/sources",
        "/income/overtime/settings",
        "/goals",
        f"/goals/{goals[0]}",
        f"/goals/{goals[0]}/subgoals",
        "/allocations/summary",
        "/dashboard/summary",
    ):
        make.get(path)
    for path in ("/expenses", "/income/extra"):
        for params in _filter_combinations(account_id=account, budget_category_id=category):
            assert api.get(path, params).status_code == 200
    for params in _filter_combinations(goal_id=goals[0]):
        assert api.get("/allocations", params).status_code == 200
    recent_allocation_summary(api.user)

    unused = [
        index
        for index in declared_indexes()
        if not any(serves(index, needed) for needed in firestore_indexes)
    ]
    assert not unused, "Declared, but no query above needs them (each one slows every write)"
    assert len(declared_indexes()) == len(firestore_indexes)


@pytest.mark.parametrize("missing", declared_indexes(), ids=lambda i: f"{i[0]}-{len(i[1])}")
def test_removing_any_index_would_be_noticed(missing):
    collection, fields = missing
    split = next(i for i, (name, _) in enumerate(fields) if not name.endswith("_id"))
    query = _where(
        get_client().collection(collection), *[(name, "==", "x") for name, _ in fields[:split]]
    )
    for name, direction in fields[split:]:
        query = query.order_by(name, direction=direction)

    query.get()  # served by the file as it is
    with enforce_indexes([i for i in declared_indexes() if i != missing]):
        with pytest.raises(FailedPrecondition, match="requires an index"):
            query.get()


NEEDS_INDEX = {
    "equality and sort": lambda c: _where(c, ("a", "==", 1)).order_by("b"),
    "equality and range": lambda c: _where(c, ("a", "==", 1), ("b", ">", 1)),
    "two sorts": lambda c: c.order_by("a").order_by("b"),
}
NEEDS_NO_INDEX = {
    "no filter": lambda c: c,
    "equalities only": lambda c: _where(c, ("a", "==", 1), ("b", "==", 1)),
    "one sort": lambda c: c.order_by("a", direction=DESC),
    "one range": lambda c: _where(c, ("a", ">", 1), ("a", "<", 5)),
    "range sorted by itself": lambda c: _where(c, ("a", ">", 1)).order_by("a"),
}


@pytest.mark.parametrize("build", NEEDS_INDEX.values(), ids=NEEDS_INDEX)
@pytest.mark.parametrize("run", [lambda q: list(q.stream()), lambda q: q.count().get()])
def test_query_without_its_index_is_refused(build, run):
    with pytest.raises(FailedPrecondition, match="requires an index"):
        run(build(get_client().collection("things")))


@pytest.mark.parametrize("build", NEEDS_NO_INDEX.values(), ids=NEEDS_NO_INDEX)
def test_query_served_by_automatic_indexes_is_allowed(build, firestore_indexes):
    build(get_client().collection("things")).get()

    assert not firestore_indexes


@pytest.mark.parametrize(
    "build",
    [
        lambda c: _where(c, ("a", "in", [1, 2])),
        lambda c: _where(c, ("a", "array_contains", 1)),
        lambda c: _where(c, ("a", "==", None)),
        lambda c: _where(c, ("a", ">", 1), ("b", ">", 1)),
    ],
    ids=["in", "array_contains", "is null", "two ranges"],
)
def test_unsupported_query_shape_is_an_error_not_a_guess(build):
    with pytest.raises(NotImplementedError):
        build(get_client().collection("things")).get()


def test_index_must_match_fields_and_directions():
    needed = ("things", frozenset({"a", "b"}), (("c", "DESCENDING"),))
    asc, desc = "ASCENDING", "DESCENDING"

    assert serves(("things", [("b", asc), ("a", asc), ("c", desc)]), needed)
    assert not serves(("things", [("a", asc), ("b", asc), ("c", asc)]), needed)
    assert not serves(("things", [("a", asc), ("b", asc)]), needed)
    assert not serves(("things", [("a", asc), ("c", desc)]), needed)
    assert not serves(("others", [("a", asc), ("b", asc), ("c", desc)]), needed)
    assert describe(needed) == "things: a ASCENDING, b ASCENDING, c DESCENDING"
