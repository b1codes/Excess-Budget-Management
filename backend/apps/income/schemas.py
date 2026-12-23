import uuid
from datetime import date, datetime
from decimal import Decimal
from pydantic import condecimal
from ninja import Schema
from apps.common.fields import Description, Name


class IncomeSourceIn(Schema):
    name: Name
    expected_amount: condecimal(max_digits=12, decimal_places=2)
    frequency: Name


class IncomeSourcePatch(Schema):
    name: Name | None = None
    expected_amount: condecimal(max_digits=12, decimal_places=2) | None = None
    frequency: Name | None = None


class IncomeSourceOut(Schema):
    id: uuid.UUID
    name: str
    expected_amount: Decimal
    frequency: str
    created_at: datetime


class ExtraIncomeIn(Schema):
    amount: condecimal(max_digits=12, decimal_places=2)
    description: Description = ""
    date_received: date
    account_id: uuid.UUID | None = None
    budget_category_id: uuid.UUID | None = None  # Task 11 will wire this to budget.BudgetCategory


class ExtraIncomePatch(Schema):
    amount: condecimal(max_digits=12, decimal_places=2) | None = None
    description: Description | None = None
    date_received: date | None = None
    account_id: uuid.UUID | None = None
    budget_category_id: uuid.UUID | None = None  # Task 11 will wire this to budget.BudgetCategory


class ExtraIncomeOut(Schema):
    id: uuid.UUID
    amount: Decimal
    description: str
    date_received: date
    account_id: uuid.UUID | None = None
    budget_category_id: uuid.UUID | None = None  # Will be None until Task 11 adds the FK
    created_at: datetime


_ZERO = Decimal("0")
_ONE = Decimal("1")


class OvertimeSettingsIn(Schema):
    hourly_base_rate: condecimal(ge=_ZERO, max_digits=12, decimal_places=2) | None = None
    overtime_multiplier: condecimal(ge=_ZERO, max_digits=4, decimal_places=2) | None = None
    # A fraction, as the app's form says ("0.00 to 1.00"), not a percentage.
    estimated_tax_rate: condecimal(ge=_ZERO, le=_ONE, max_digits=4, decimal_places=2) | None = None


class OvertimeSettingsOut(Schema):
    hourly_base_rate: Decimal
    overtime_multiplier: Decimal
    estimated_tax_rate: Decimal
    created_at: datetime
    updated_at: datetime


class OvertimeProjectionRequest(Schema):
    # Non-negative inputs keep monthly income >= 0, so the "with overtime"
    # divisor (standard_contribution + monthly overtime) can't reach zero.
    overtime_hours_per_week: condecimal(ge=_ZERO, max_digits=5, decimal_places=2)
    goal_id: uuid.UUID | None = None
    subgoal_id: uuid.UUID | None = None
    standard_contribution: condecimal(ge=_ZERO, max_digits=12, decimal_places=2) = Decimal("0.00")
    # The rates being edited, so the projection can preview them before
    # they're saved. Each one left out falls back to the saved setting.
    hourly_base_rate: condecimal(ge=_ZERO, max_digits=12, decimal_places=2) | None = None
    overtime_multiplier: condecimal(ge=_ZERO, max_digits=4, decimal_places=2) | None = None
    estimated_tax_rate: condecimal(ge=_ZERO, le=_ONE, max_digits=4, decimal_places=2) | None = None


class OvertimeProjectionOut(Schema):
    net_hourly_rate: Decimal
    weekly_overtime_net_income: Decimal
    monthly_overtime_net_income: Decimal
    total_hours_needed: Decimal | None = None
    months_to_complete_standard: Decimal | None = None
    months_to_complete_with_overtime: Decimal | None = None
    months_saved: Decimal | None = None
