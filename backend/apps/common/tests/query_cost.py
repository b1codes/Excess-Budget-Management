"""Counts what a piece of code costs: Firestore document reads and writes,
round trips to Firestore, and SQL queries.

Reads are counted the way Firestore bills them, by documents rather than by
calls: every document a query returns is a read, and so is an empty result or a
lookup of a missing document. One `stream()` over 500 documents is 500 reads.
"""

from collections import Counter
from contextlib import contextmanager
from dataclasses import dataclass, field
from unittest import mock

from django.db import connection
from django.test.utils import CaptureQueriesContext
from google.cloud.firestore_v1.services.firestore import FirestoreClient
from google.cloud.firestore_v1.types import RunQueryRequest

# Everything the Firestore library can ask the server for. Those without a rule
# below raise, so that a new way of reading can't go uncounted.
_RPCS = (
    "batch_get_documents",
    "batch_write",
    "commit",
    "create_document",
    "delete_document",
    "execute_pipeline",
    "get_document",
    "list_collection_ids",
    "list_documents",
    "listen",
    "partition_query",
    "run_aggregation_query",
    "run_query",
    "update_document",
    "write",
)


@dataclass
class Cost:
    reads: int = 0  # documents
    writes: int = 0  # documents, deletes included
    calls: int = 0  # round trips to Firestore
    sql: int = 0
    details: Counter = field(default_factory=Counter)  # what -> documents
    statements: list[str] = field(default_factory=list)

    def explain(self) -> str:
        lines = [f"  {count:>4}  {what}" for what, count in sorted(self.details.items())]
        lines += [f"   sql  {statement[:140]}" for statement in self.statements]
        return "\n".join(lines) or "  nothing"


def _collection(document_name: str) -> str:
    return document_name.rsplit("/", 2)[-2]


@contextmanager
def measure_cost():
    """Yields a Cost that is complete once the block ends."""
    cost = Cost()

    def reading(count: int, what: str) -> None:
        cost.reads += count
        cost.details[what] += count

    def run_query(original, self, request, **kwargs):
        cost.calls += 1
        query = RunQueryRequest(request).structured_query
        documents = query.offset  # billed too, although nothing comes back for it
        # A generator, like the original: the query runs as it's consumed.
        try:
            for response in original(self, request=request, **kwargs):
                documents += bool(response.document.name)
                yield response
        finally:
            reading(max(documents, 1), f"read by querying {query.from_[0].collection_id}")

    def batch_get_documents(original, self, request, **kwargs):
        cost.calls += 1
        for name in request["documents"]:
            reading(1, f"read by id from {_collection(name)}")
        return original(self, request=request, **kwargs)

    def commit(original, self, request, **kwargs):
        cost.calls += 1
        for write in request["writes"]:
            name = write.delete or write.update.name or write.transform.document
            cost.writes += 1
            cost.details[f"written to {_collection(name)}"] += 1
        return original(self, request=request, **kwargs)

    rules = {f.__name__: f for f in (run_query, batch_get_documents, commit)}

    def counted(name):
        original = getattr(FirestoreClient, name)
        rule = rules.get(name)

        def call(self, request=None, **kwargs):
            if rule is None:
                raise NotImplementedError(f"Teach query_cost.py what {name} costs.")
            return rule(original, self, request, **kwargs)

        return mock.patch.object(FirestoreClient, name, call)

    patches = [counted(name) for name in _RPCS]
    with CaptureQueriesContext(connection) as queries:
        for patch in patches:
            patch.start()
        try:
            yield cost
        finally:
            for patch in patches:
                patch.stop()
    # Savepoints come from TestCase-style transactions as much as from the code.
    cost.statements = [
        q["sql"]
        for q in queries.captured_queries
        if not q["sql"].startswith(("SAVEPOINT", "RELEASE SAVEPOINT", "BEGIN", "COMMIT"))
    ]
    cost.sql = len(cost.statements)
