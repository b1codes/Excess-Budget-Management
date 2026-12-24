"""The counter behind test_query_budgets.py, against known amounts of work."""

import pytest
from google.api_core.exceptions import NotFound

from apps.common.firestore import get_client
from apps.users.models import User

from .query_cost import measure_cost

pytestmark = pytest.mark.django_db  # it counts SQL too


@pytest.fixture
def things():
    things = get_client().collection("things")
    for i in range(4):
        things.document(str(i)).set({"i": i})
    return things


READS = {
    "a query reads each document": (lambda c: list(c.stream()), 4, 1),
    "a limit reads less": (lambda c: list(c.limit(3).stream()), 3, 1),
    "skipped documents are billed": (lambda c: list(c.order_by("i").offset(3).stream()), 4, 1),
    "an empty result is billed as one": (lambda c: list(c.where("i", "==", 9).stream()), 1, 1),
    "a lookup": (lambda c: c.document("1").get(), 1, 1),
    "a lookup of nothing": (lambda c: c.document("9").get(), 1, 1),
    "a lookup in a loop": (lambda c: [c.document(str(i)).get() for i in range(4)], 4, 4),
    "the same, together": (
        lambda c: list(get_client().get_all([c.document(str(i)) for i in range(4)])),
        4,
        1,
    ),
}


@pytest.mark.parametrize("read,reads,calls", READS.values(), ids=READS)
def test_reads(things, read, reads, calls):
    with measure_cost() as cost:
        read(things)

    assert (cost.reads, cost.writes, cost.calls) == (reads, 0, calls), cost.explain()


def test_writes(things):
    with measure_cost() as cost:
        things.document("new").set({"i": 5})
        batch = get_client().batch()
        batch.update(things.document("1"), {"i": 6})
        batch.delete(things.document("2"))
        batch.commit()

    assert (cost.reads, cost.writes, cost.calls) == (0, 3, 2)
    assert cost.details == {"written to things": 3}


def test_failed_work_still_counts(things):
    with measure_cost() as cost, pytest.raises(NotFound):
        things.document("gone").update({"i": 1})

    assert cost.calls == 1


def test_a_kind_of_request_it_does_not_know_is_refused(things):
    with measure_cost(), pytest.raises(NotImplementedError, match="run_aggregation_query"):
        things.count().get()


def test_sql():
    with measure_cost() as cost:
        list(User.objects.all())
        User.objects.count()

    assert cost.sql == 2
    assert "users" in cost.explain()
