"""Explicit-call replacements for the Django signal receivers in
expenses/signals.py, allocations/signals.py, goals/signals.py, and
accounts/signals.py. Firestore has no signal dispatcher, so each app's
services.py calls these directly at the point its ORM .save()/.delete()
used to trigger a signal. Operates on raw collection names — no dependency
on any specific app's models.py or services.py, so this module can be
built and tested before any of the 8 apps are converted.
"""

from collections import Counter
from google.cloud import firestore
from .firestore import get_client


def _apply_to_balance(account_id: str | None, delta_cents: int) -> None:
    """Add delta_cents to accounts/{account_id}.balance. No-op if account_id is None
    or the account doesn't exist (mirrors _apply_to_budget's existence check below)."""
    if not account_id or delta_cents == 0:
        return
    doc_ref = get_client().collection("accounts").document(account_id)
    if not doc_ref.get().exists:
        return
    doc_ref.update({"balance": firestore.Increment(delta_cents)})


def _apply_to_budget(category_id: str | None, raw_delta_cents: int) -> None:
    """Apply raw_delta_cents to budget_categories/{category_id}.spent_amount.

    raw_delta_cents is treated as "expense semantics":
    - expense category: spent_amount += raw_delta_cents
    - income category:  spent_amount -= raw_delta_cents (sign flipped)
    """
    if not category_id or raw_delta_cents == 0:
        return
    doc_ref = get_client().collection("budget_categories").document(category_id)
    snapshot = doc_ref.get()
    if not snapshot.exists:
        return
    category_type = snapshot.get("category_type")
    delta = raw_delta_cents if category_type == "expense" else -raw_delta_cents
    doc_ref.update({"spent_amount": firestore.Increment(delta)})


def restore_balances(batch, rows) -> None:
    """Add to `batch` giving each account back what `rows` (expense or allocation
    snapshots about to be deleted) took from it. One lookup and one write per
    account, however many rows. Accounts that no longer exist are skipped."""
    totals = Counter()
    for row in rows:
        data = row.to_dict()
        if data.get("account_id"):
            totals[data["account_id"]] += data["amount"]
    accounts = get_client().collection("accounts")
    refs = [accounts.document(account_id) for account_id, cents in totals.items() if cents]
    for account in get_client().get_all(refs) if refs else ():
        if account.exists:
            batch.update(account.reference, {"balance": firestore.Increment(totals[account.id])})


def apply_expense_effects(old: dict | None, new: dict | None) -> None:
    """Port of expenses/signals.py's Expense post_save/post_delete receivers.
    Pass old=None on create, new=None on delete, both on update."""
    if old is not None:
        _apply_to_balance(old["account_id"], old["amount_cents"])
        _apply_to_budget(old["budget_category_id"], -old["amount_cents"])
    if new is not None:
        _apply_to_balance(new["account_id"], -new["amount_cents"])
        _apply_to_budget(new["budget_category_id"], new["amount_cents"])


def apply_extra_income_effects(old: dict | None, new: dict | None) -> None:
    """Port of expenses/signals.py's ExtraIncome post_save/post_delete receivers
    (income credits balance/budget with signs mirrored from an expense)."""
    if old is not None:
        _apply_to_balance(old["account_id"], -old["amount_cents"])
        _apply_to_budget(old["budget_category_id"], old["amount_cents"])
    if new is not None:
        _apply_to_balance(new["account_id"], new["amount_cents"])
        _apply_to_budget(new["budget_category_id"], -new["amount_cents"])


def recompute_subgoal_parent(goal_id: str) -> None:
    """Port of goals/signals.py's Subgoal post_save/post_delete receivers:
    re-sum all sibling subgoals' target/current amounts onto the parent Goal.
    No-op if the goal itself doesn't exist (e.g. orphaned/racing delete)."""
    client = get_client()
    goal_ref = client.collection("goals").document(goal_id)
    if not goal_ref.get().exists:
        return
    subgoals = list(client.collection("sub_goals").where("goal_id", "==", goal_id).stream())
    if not subgoals:
        return
    target_total = sum(s.get("target_amount") for s in subgoals)
    current_total = sum(s.get("current_amount") for s in subgoals)
    goal_ref.update({"target_amount": target_total, "current_amount": current_total})


def recompute_goal_from_accounts(goal_id: str) -> None:
    """Port of goals/signals.py's GoalAccount post_save/post_delete receivers
    (and reused by accounts/services.py's balance-change path): re-sum linked
    accounts' balances onto the Goal's current_amount.
    No-op if the goal itself doesn't exist (e.g. orphaned/racing delete)."""
    recompute_goals_from_accounts([goal_id])


def recompute_goals_from_accounts(goal_ids) -> None:
    """The same for several goals. Reads each account once, even if all of the
    goals are linked to it."""
    if not goal_ids:
        return
    client = get_client()
    goal_refs = [client.collection("goals").document(goal_id) for goal_id in set(goal_ids)]
    linked = {
        goal.reference: [
            link.get("account_id")
            for link in client.collection("goal_accounts").where("goal_id", "==", goal.id).stream()
        ]
        for goal in client.get_all(goal_refs)
        if goal.exists
    }
    if not linked:
        return
    account_ids = {account_id for ids in linked.values() for account_id in ids}
    account_refs = [client.collection("accounts").document(i) for i in account_ids]
    balances = {
        account.id: account.get("balance")
        for account in (client.get_all(account_refs) if account_refs else ())
        if account.exists
    }
    batch = client.batch()
    for goal_ref, ids in linked.items():
        batch.update(goal_ref, {"current_amount": sum(balances.get(i, 0) for i in ids)})
    batch.commit()


def _apply_progress(sub_goal_id: str | None, goal_id: str, delta_cents: int) -> None:
    client = get_client()
    if sub_goal_id:
        subgoal_ref = client.collection("sub_goals").document(sub_goal_id)
        if subgoal_ref.get().exists:
            subgoal_ref.update({"current_amount": firestore.Increment(delta_cents)})
            recompute_subgoal_parent(goal_id)
    else:
        goal_ref = client.collection("goals").document(goal_id)
        if goal_ref.get().exists:
            goal_ref.update({"current_amount": firestore.Increment(delta_cents)})


def apply_allocation_effects(old: dict | None, new: dict | None) -> None:
    """Port of allocations/signals.py's GoalAllocation post_save/post_delete receivers."""
    if old is not None:
        _apply_to_balance(old["account_id"], old["amount_cents"])
        _apply_progress(old["sub_goal_id"], old["goal_id"], -old["amount_cents"])
    if new is not None:
        _apply_to_balance(new["account_id"], -new["amount_cents"])
        _apply_progress(new["sub_goal_id"], new["goal_id"], new["amount_cents"])
