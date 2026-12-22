"""firestore.rules: nobody reaches Firestore except through the API.

Uses the emulator's REST API the way a web or mobile client would. Runs in its
own emulator project, because loaded rules stay in force for the whole project.
"""

import base64
import json
import re
import urllib.error
import urllib.request
from pathlib import Path

import pytest
from django.conf import settings

from apps.common.firestore import get_client

PROJECT = "excess-rules-test"
RULES = Path(settings.BASE_DIR) / "firestore.rules"
OPEN_RULES = """
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} { allow read, write: if true; }
  }
}
"""


def _collections() -> list[str]:
    """Every collection named in the backend's source."""
    pattern = re.compile(r"""(?:\w*COLLECTION = |\.collection\()"(\w+)\"""")
    sources = [p for p in Path(settings.BASE_DIR, "apps").rglob("*.py") if "tests" not in p.parts]
    return sorted({name for p in sources for name in pattern.findall(p.read_text())})


COLLECTIONS = _collections()


def _firebase_token() -> str:
    """The emulator accepts unsigned tokens as signed-in Firebase users."""

    def part(data):
        return base64.urlsafe_b64encode(json.dumps(data).encode()).rstrip(b"=").decode()

    claims = {"sub": "user-1", "user_id": "user-1", "aud": PROJECT, "iat": 0, "exp": 9999999999}
    claims["iss"] = f"https://securetoken.google.com/{PROJECT}"
    return f"{part({'alg': 'none', 'typ': 'JWT'})}.{part(claims)}."


TOKENS = {"anonymous": None, "signed in": _firebase_token()}


def _request(emulator, method, path, body=None, token=None) -> int:
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(
        f"{emulator}{path}",
        method=method,
        headers=headers,
        data=None if body is None else json.dumps(body).encode(),
    )
    try:
        with urllib.request.urlopen(request) as response:
            return response.status
    except urllib.error.HTTPError as e:
        return e.code


def _load_rules(emulator, rules: str):
    body = {"rules": {"files": [{"name": "firestore.rules", "content": rules}]}}
    path = f"/emulator/v1/projects/{PROJECT}:securityRules"
    assert _request(emulator, "PUT", path, body) == 200


@pytest.fixture
def emulator(monkeypatch):
    """The backend and the emulator, both on PROJECT, with firestore.rules loaded."""
    host = f"http://{get_client()._emulator_host}"
    monkeypatch.setenv("GOOGLE_CLOUD_PROJECT", PROJECT)
    get_client.cache_clear()
    path = f"/emulator/v1/projects/{PROJECT}/databases/(default)/documents"
    assert _request(host, "DELETE", path) == 200
    _load_rules(host, RULES.read_text())
    yield host
    get_client.cache_clear()


def _client_attempts(emulator, collection, token) -> dict[str, int]:
    documents = f"/v1/projects/{PROJECT}/databases/(default)/documents"
    # Owned by the signed-in user, to catch a rule that lets owners in.
    document = {"fields": {"user_id": {"stringValue": "user-1"}}}
    query = {"structuredQuery": {"from": [{"collectionId": collection}]}}
    get_client().collection(collection).document("existing").set({"user_id": "user-1"})

    def call(method, path, body=None):
        return _request(emulator, method, f"{documents}{path}", body, token)

    return {
        "get": call("GET", f"/{collection}/existing"),
        "list": call("GET", f"/{collection}"),
        "query": call("POST", ":runQuery", query),
        "create": call("POST", f"/{collection}?documentId=new", document),
        "update": call("PATCH", f"/{collection}/existing", document),
        "delete": call("DELETE", f"/{collection}/existing"),
    }


def test_collections_are_found_in_the_source():
    assert set(COLLECTIONS) >= {
        "accounts",
        "allocation_suggestions",
        "allocations",
        "budget_categories",
        "expenses",
        "extra_income",
        "goal_accounts",
        "goals",
        "income_sources",
        "sub_goals",
    }


@pytest.mark.parametrize("token", TOKENS.values(), ids=TOKENS)
@pytest.mark.parametrize("collection", [*COLLECTIONS, "some_future_collection"])
def test_direct_client_access_is_denied(emulator, collection, token):
    attempts = _client_attempts(emulator, collection, token)

    assert attempts == dict.fromkeys(attempts, 403)
    existing = get_client().collection(collection).document("existing").get()
    assert existing.to_dict() == {"user_id": "user-1"}


@pytest.mark.parametrize("token", TOKENS.values(), ids=TOKENS)
def test_the_same_requests_succeed_under_open_rules(emulator, token):
    """The 403s above come from firestore.rules, not from malformed requests."""
    _load_rules(emulator, OPEN_RULES)

    attempts = _client_attempts(emulator, "accounts", token)

    assert attempts == dict.fromkeys(attempts, 200)


def test_backend_is_not_affected_by_the_rules(emulator, api, make):
    account = make.account(balance="100.00")
    category = make.category()
    make.expense(category["id"], amount="10.00", account_id=account["id"])

    assert make.get(f"/accounts/{account['id']}")["balance"] == "90.00"
    assert len(api.get("/expenses").json()) == 1
    assert api.delete(f"/accounts/{account['id']}").status_code == 204


def test_firebase_json_deploys_these_files():
    config = json.loads((Path(settings.BASE_DIR) / "firebase.json").read_text())["firestore"]

    assert Path(settings.BASE_DIR, config["rules"]) == RULES
    assert Path(settings.BASE_DIR, config["indexes"]).name == "firestore.indexes.json"
