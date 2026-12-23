"""Inputs that used to get a 500 (or worse), found by test_api_fuzz.py and by
following up on what it found. Each is pinned here so it stays fixed without
depending on the fuzzer's luck."""

import pytest

from apps.common.tests.test_api_contract import PARAM_ROUTES, VALID_BODIES, _call, _fill

pytestmark = pytest.mark.django_db

# The most a money field accepts (max_digits=12, decimal_places=2).
MAX_AMOUNT = "9999999999.99"


# --- Ids -----------------------------------------------------------------------
#
# Firestore rejects some document ids outright (reserved `__x__` names, `.` and
# anything over 1500 bytes), which surfaced as a 500.


@pytest.mark.parametrize("bad_id", ["__0__", "__proto__", ".", "..", "x" * 1501, "%00"])
@pytest.mark.parametrize("method,path", PARAM_ROUTES)
def test_id_firestore_rejects_is_not_found(api, method, path, bad_id):
    r = _call(api.client, method, _fill(path, bad_id), VALID_BODIES.get((method, path)))
    assert r.status_code == 404


def test_id_in_another_spelling_is_not_found(api, make):
    # uuid.UUID() accepts these, but the stored document has only one id.
    account_id = make.account()["id"]
    for spelling in (account_id.upper(), account_id.replace("-", ""), f"{{{account_id}}}"):
        if spelling != account_id:
            assert api.patch(f"/accounts/{spelling}", {"name": "x"}).status_code == 404


# --- Allocation summary ----------------------------------------------------------


@pytest.mark.parametrize("days", [739972, 10**12, -(10**12), 0, -1])
def test_summary_rejects_days_out_of_range(api, days):
    assert api.get("/allocations/summary", {"days": days}).status_code == 422


def test_summary_accepts_ten_years(api):
    assert api.get("/allocations/summary", {"days": 3650}).status_code == 200


# --- Suggestions -------------------------------------------------------------------


@pytest.mark.parametrize("excess", ["-1", "0"])
def test_suggestions_need_funds_to_allocate(api, excess):
    # Reached the paid Gemini call, and then blamed it for "allocating more
    # than the excess funds" with a 502.
    assert api.post("/suggestions/generate", {"excess_funds": excess}).status_code == 422


# --- Totals bigger than any single amount ----------------------------------------
#
# Totals were declared with the same 12-digit limit as the inputs they add up,
# so responses failed validation: every goal, category or dashboard request
# returned a 500 from then on.


def test_dashboard_totals_can_exceed_the_input_limit(make):
    for _ in range(2):
        make.account(balance=MAX_AMOUNT)
        make.goal(target_amount=MAX_AMOUNT)
        make.category(limit_amount=MAX_AMOUNT)
    summary = make.get("/dashboard/summary")
    assert summary["total_balance"] == "19999999999.98"
    assert summary["goals_total_target"] == "19999999999.98"
    assert summary["budgets_total_limit"] == "19999999999.98"


def test_goal_totals_can_exceed_the_input_limit(make):
    goal = make.goal()
    for _ in range(2):
        make.subgoal(goal["id"], target_amount=MAX_AMOUNT, current_amount=MAX_AMOUNT)
    [listed] = make.get("/goals")
    assert listed["target_amount"] == "19999999999.98"
    assert listed["current_amount"] == "19999999999.98"


def test_subgoal_progress_can_exceed_the_input_limit(make):
    goal = make.goal()
    subgoal = make.subgoal(goal["id"], current_amount=MAX_AMOUNT)
    make.allocation(goal["id"], amount=MAX_AMOUNT, sub_goal_id=subgoal["id"])
    [listed] = make.get(f"/goals/{goal['id']}/subgoals")
    assert listed["current_amount"] == "19999999999.98"


def test_category_spending_can_exceed_the_input_limit(make):
    category = make.category()
    for _ in range(2):
        make.expense(category["id"], amount=MAX_AMOUNT)
    [listed] = make.get("/budget/categories")
    assert listed["spent_amount"] == "19999999999.98"


# --- Text and numbers the stores can't hold ----------------------------------------


@pytest.mark.parametrize("icon_code", [2**63, -1, 0x110000])
def test_icon_code_must_be_a_code_point(api, make, icon_code):
    # Over 64 bits, Firestore refuses it. Any other non-code-point crashes the
    # Flutter client when it draws the icon.
    category = make.category()
    data = {"name": "x", "limit_amount": "1", "icon_code": icon_code}
    assert api.post("/budget/categories", data).status_code == 422
    path = f"/budget/categories/{category['id']}"
    assert api.patch(path, {"icon_code": icon_code}).status_code == 422


def test_text_over_firestores_limit_is_rejected(api, make):
    # A document holds 1 MiB at most.
    huge = "x" * (1024 * 1024 + 1)
    category = make.category()
    goal = make.goal()
    subgoal = make.subgoal(goal["id"])
    source = make.income_source()
    expense = make.expense(category["id"])
    extra = make.extra_income()
    dated = {"amount": "1", "description": huge}
    creates = [
        ("/expenses", {**dated, "date": "2026-01-15", "budget_category_id": category["id"]}),
        ("/income/extra", {**dated, "date_received": "2026-01-15"}),
        ("/income/sources", {"name": "x", "expected_amount": "1", "frequency": huge}),
    ]
    patches = [
        (f"/budget/categories/{category['id']}", "name"),
        (f"/budget/categories/{category['id']}", "color_hex"),
        (f"/goals/{goal['id']}", "name"),
        (f"/goals/{goal['id']}/subgoals/{subgoal['id']}", "name"),
        (f"/income/sources/{source['id']}", "name"),
        (f"/income/sources/{source['id']}", "frequency"),
        (f"/expenses/{expense['id']}", "description"),
        (f"/income/extra/{extra['id']}", "description"),
    ]
    for path, data in creates:
        assert api.post(path, data).status_code == 422, path
    for path, field in patches:
        assert api.patch(path, {field: huge}).status_code == 422, (path, field)


def test_a_name_cannot_be_patched_to_blank(api, make):
    # Creating with a blank name was already rejected.
    goal = make.goal()
    paths = [
        f"/budget/categories/{make.category()['id']}",
        f"/goals/{goal['id']}",
        f"/goals/{goal['id']}/subgoals/{make.subgoal(goal['id'])['id']}",
        f"/income/sources/{make.income_source()['id']}",
    ]
    for path in paths:
        assert api.patch(path, {"name": ""}).status_code == 422, path


@pytest.mark.parametrize("field", ["full_name", "avatar_url"])
@pytest.mark.parametrize("value", ["x" * 201, "a\x00b"])
def test_profile_text_must_fit_the_postgres_column(api, field, value):
    # SQLite (these tests) stores both; Postgres (production) raises, so check
    # that they never get that far.
    assert api.patch("/auth/me", {field: value}).status_code == 422
