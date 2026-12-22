import uuid
from datetime import datetime
from decimal import Decimal
from typing import Literal
from pydantic import condecimal
from ninja import Schema
from apps.common.fields import ColorHex, IconCode, Name

CategoryType = Literal["expense", "income"]


class BudgetCategoryIn(Schema):
    name: Name
    limit_amount: condecimal(max_digits=12, decimal_places=2)
    category_type: CategoryType = "expense"
    icon_code: IconCode | None = None
    color_hex: ColorHex | None = None


class BudgetCategoryPatch(Schema):
    name: Name | None = None
    limit_amount: condecimal(max_digits=12, decimal_places=2) | None = None
    category_type: CategoryType | None = None
    icon_code: IconCode | None = None
    color_hex: ColorHex | None = None


class BudgetCategoryOut(Schema):
    id: uuid.UUID
    name: str
    limit_amount: condecimal(max_digits=12, decimal_places=2)
    spent_amount: Decimal  # a total, so not bound by the input limit
    category_type: CategoryType
    icon_code: int | None = None
    color_hex: str | None = None
    created_at: datetime
