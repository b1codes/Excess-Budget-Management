"""Prepares a target for tool/dast.sh.

Signs up a user, creates one of every resource, and writes a copy of the OpenAPI
schema with those ids as the example values. Without them ZAP makes ids up,
and never gets past "not found". DELETE operations are left out of the copy,
because the first one would undo that.

Prints the user's access token. Usage: dast_target.py <base url> <schema> <copy>
"""

import json
import sys
import urllib.request


def main(base: str, source: str, target: str) -> None:
    token = None

    def post(path: str, body: dict) -> dict:
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"
        request = urllib.request.Request(  # noqa: S310  (our own http:// address)
            f"{base}/api/v1{path}", json.dumps(body).encode(), headers
        )
        with urllib.request.urlopen(request) as response:  # noqa: S310
            return json.load(response)

    token = post(
        "/auth/signup", {"email": "dast@example.com", "password": "correct horse battery"}
    )["access"]
    day = "2026-01-15"
    account = post("/accounts", {"name": "Checking", "balance": "100.00"})["id"]
    category = post("/budget/categories", {"name": "Food", "limit_amount": "500.00"})["id"]
    goal = post("/goals", {"name": "Trip", "target_amount": "900.00", "type": "short_term"})["id"]
    subgoal = post(f"/goals/{goal}/subgoals", {"name": "Flights", "target_amount": "300.00"})["id"]
    post(f"/goals/{goal}/accounts", {"account_id": account})
    expense = {"budget_category_id": category, "amount": "5.00", "date": day}
    source_ = {"name": "Salary", "expected_amount": "3000.00", "frequency": "monthly"}
    ids = {
        "account_id": account,
        "category_id": category,
        "budget_category_id": category,
        "goal_id": goal,
        "sid": subgoal,
        "sub_goal_id": subgoal,
        "subgoal_id": subgoal,
        "expense_id": post("/expenses", expense)["id"],
        "extra_id": post("/income/extra", {"amount": "5.00", "date_received": day})["id"],
        "source_id": post("/income/sources", source_)["id"],
        "allocation_id": post("/allocations", {"goal_id": goal, "amount": "5.00"})["id"],
    }

    with open(source) as f:
        schema = json.load(f)
    for operations in schema["paths"].values():
        operations.pop("delete", None)
        for operation in operations.values():
            for parameter in operation.get("parameters", []):
                if parameter["name"] in ids:
                    parameter["example"] = ids[parameter["name"]]
                elif parameter["in"] == "path":
                    sys.exit(f"No example for path parameter {parameter['name']}: add it to `ids`.")
    for component in schema["components"]["schemas"].values():
        for name, node in component.get("properties", {}).items():
            # ZAP can't make a valid value for a choice of types, and an invalid
            # one stops at validation. Take the first, or for money the string.
            choices = [c for c in node.get("anyOf", []) if c.get("type") != "null"]
            if choices:
                money = any(c.get("type") == "number" for c in choices)
                component["properties"][name] = (
                    {"type": "string", "example": "1.00"} if money else choices[0]
                )
            if name in ids:
                component["properties"][name] = {
                    "type": "string",
                    "format": "uuid",
                    "example": ids[name],
                }
    with open(target, "w") as f:
        json.dump(schema, f)
    print(token)


if __name__ == "__main__":
    main(*sys.argv[1:])
