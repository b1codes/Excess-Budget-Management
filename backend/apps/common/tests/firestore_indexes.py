"""Makes the Firestore emulator refuse queries that production would refuse.

Production Firestore answers a query that needs a composite index it doesn't
have with FAILED_PRECONDITION. The emulator just runs it (its --require-indexes
flag only works in Datastore mode), so a missing index passes every test and
then turns the endpoint into a 500 once deployed.

`enforce_indexes` closes that gap: conftest.py wraps every test in it, so any
query the suite makes must be served by firestore.indexes.json.
"""

import json
from contextlib import contextmanager
from pathlib import Path
from unittest import mock

from django.conf import settings
from google.api_core.exceptions import FailedPrecondition
from google.cloud.firestore_v1.base_query import BaseQuery
from google.cloud.firestore_v1.types import StructuredQuery

INDEX_FILE = Path(settings.BASE_DIR) / "firestore.indexes.json"

_Op = StructuredQuery.FieldFilter.Operator
_RANGE_OPS = {
    _Op.LESS_THAN,
    _Op.LESS_THAN_OR_EQUAL,
    _Op.GREATER_THAN,
    _Op.GREATER_THAN_OR_EQUAL,
}

# (collection, equality fields in any order, then ((field, direction), ...))
IndexKey = tuple[str, frozenset[str], tuple[tuple[str, str], ...]]


def _field_filters(where) -> list:
    """The AND-ed field filters of a query's where clause."""
    kind = where._pb.WhichOneof("filter_type")
    if kind is None:
        return []
    if kind == "field_filter":
        return [where.field_filter]
    composite = where.composite_filter if kind == "composite_filter" else None
    if composite and composite.op == StructuredQuery.CompositeFilter.Operator.AND:
        return [f for part in composite.filters for f in _field_filters(part)]
    raise NotImplementedError(f"Teach firestore_indexes.py which index a {kind} needs.")


def required_index(query: StructuredQuery) -> IndexKey | None:
    """The composite index `query` needs, or None if the automatic single-field
    indexes are enough. Handles the query shapes the backend uses (==, ranges and
    order_by, joined by AND) and refuses to guess about any other."""
    (source,) = query.from_
    if source.all_descendants:
        raise NotImplementedError("Collection group queries need COLLECTION_GROUP indexes.")

    equal, ranged = set(), []
    for f in _field_filters(query.where):
        if f.op == _Op.EQUAL:
            equal.add(f.field.field_path)
        elif f.op in _RANGE_OPS:
            ranged.append(f.field.field_path)
        else:
            raise NotImplementedError(f"Teach firestore_indexes.py which index {f.op.name} needs.")

    ordered = [(o.field.field_path, o.direction.name) for o in query.order_by]
    if len(set(ranged)) > 1:
        raise NotImplementedError("Ranges on several fields: index order depends on the data.")
    if ranged and not ordered:
        ordered = [(ranged[0], "ASCENDING")]  # Firestore's implicit order

    if len(ordered) + bool(equal) < 2:
        return None
    return source.collection_id, frozenset(equal), tuple(ordered)


def declared_indexes(path: Path = INDEX_FILE) -> list[tuple[str, list[tuple[str, str]]]]:
    return [
        (index["collectionGroup"], [(f["fieldPath"], f["order"]) for f in index["fields"]])
        for index in json.loads(path.read_text())["indexes"]
        if index["queryScope"] == "COLLECTION"
    ]


def serves(index: tuple[str, list[tuple[str, str]]], needed: IndexKey) -> bool:
    """Equality fields first, in any order, then exactly the sort order.

    Firestore can sometimes merge several smaller indexes instead. That is
    deliberately not accepted: one index per query shape is easier to check."""
    collection, fields = index
    needed_collection, equal, ordered = needed
    prefix = fields[: len(equal)]
    return (
        collection == needed_collection
        and {name for name, _ in prefix} == equal
        and tuple(fields[len(equal) :]) == ordered
    )


def describe(needed: IndexKey) -> str:
    collection, equal, ordered = needed
    fields = [f"{name} ASCENDING" for name in sorted(equal)] + [" ".join(o) for o in ordered]
    return f"{collection}: {', '.join(fields)}"


@contextmanager
def enforce_indexes(indexes=None):
    """Raise what production would for any query without its composite index.
    Yields the set of composite indexes needed so far."""
    indexes = declared_indexes() if indexes is None else indexes
    needed: set[IndexKey] = set()
    to_protobuf = BaseQuery._to_protobuf

    # Every way of running a query (stream, get, count, on_snapshot) builds its
    # request with this. test_firestore_indexes.py fails if a library upgrade
    # changes that.
    def checked(self):
        query = to_protobuf(self)
        key = required_index(query)
        if key is not None:
            needed.add(key)
            if not any(serves(index, key) for index in indexes):
                raise FailedPrecondition(
                    f"The query requires an index. Add it to firestore.indexes.json: {describe(key)}"
                )
        return query

    with mock.patch.object(BaseQuery, "_to_protobuf", checked):
        yield needed
