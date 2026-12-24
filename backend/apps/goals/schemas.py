import uuid
from datetime import date, datetime
from decimal import Decimal
from typing import Literal
from pydantic import condecimal
from ninja import Schema
from apps.common.fields import Name

GoalType = Literal["short_term", "long_term"]
GoalCategory = Literal["savings", "purchase"]


class GoalIn(Schema):
    name: Name
    target_amount: condecimal(max_digits=12, decimal_places=2) = Decimal("0.00")
    target_date: date | None = None
    type: GoalType
    category: GoalCategory = "savings"


class GoalPatch(Schema):
    name: Name | None = None
    target_amount: condecimal(max_digits=12, decimal_places=2) | None = None
    target_date: date | None = None
    type: GoalType | None = None
    category: GoalCategory | None = None


class SubgoalOut(Schema):
    id: uuid.UUID
    goal_id: uuid.UUID
    name: str
    target_amount: condecimal(max_digits=12, decimal_places=2)
    # A running total, so not bound by the input limit.
    current_amount: Decimal
    created_at: datetime


class GoalOut(Schema):
    id: uuid.UUID
    name: str
    # Sums of the goal's children, so not bound by the input limit.
    target_amount: Decimal
    current_amount: Decimal
    target_date: date | None = None
    type: GoalType
    category: GoalCategory
    created_at: datetime
    # Always present (possibly empty), so the client never has to make a
    # second request to show a goal's subgoals or linked accounts.
    sub_goals: list[SubgoalOut]
    account_ids: list[uuid.UUID]


class SubgoalIn(Schema):
    name: Name
    target_amount: condecimal(max_digits=12, decimal_places=2)
    current_amount: condecimal(max_digits=12, decimal_places=2) = Decimal("0.00")


class SubgoalPatch(Schema):
    name: Name | None = None
    target_amount: condecimal(max_digits=12, decimal_places=2) | None = None
    current_amount: condecimal(max_digits=12, decimal_places=2) | None = None


class GoalAccountIn(Schema):
    account_id: uuid.UUID


class GoalAccountOut(Schema):
    goal_id: uuid.UUID
    account_id: uuid.UUID
    created_at: datetime
