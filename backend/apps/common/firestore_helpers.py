import uuid

from .firestore import get_client
from .exceptions import NotFoundError


def _is_document_id(doc_id) -> bool:
    """Whether `doc_id` is spelled the way ids are stored. Anything else can't
    exist, and Firestore answers some of it (e.g. "__x__") with an error
    rather than "no such document"."""
    try:
        return str(uuid.UUID(str(doc_id))) == str(doc_id)
    except ValueError:
        return False


def get_owned_or_404_fs(collection: str, doc_id, user):
    """Fetch a Firestore document snapshot owned by `user`, or raise NotFoundError.
    Firestore-backed counterpart to apps/common/permissions.py::get_owned_or_404."""
    if not _is_document_id(doc_id):
        raise NotFoundError(f"{collection} not found.")
    snapshot = get_client().collection(collection).document(str(doc_id)).get()
    if not snapshot.exists or snapshot.to_dict().get("user_id") != str(user.id):
        raise NotFoundError(f"{collection} not found.")
    return snapshot
