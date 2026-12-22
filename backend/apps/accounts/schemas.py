import uuid
from datetime import datetime
from decimal import Decimal
from pydantic import condecimal
from ninja import Schema
from apps.common.fields import Name


class AccountIn(Schema):
    name: Name
    balance: condecimal(ge=Decimal("0"), max_digits=12, decimal_places=2) = Decimal("0")


class AccountPatch(Schema):
    name: Name | None = None
    balance: condecimal(ge=Decimal("0"), max_digits=12, decimal_places=2) | None = None


class AccountOut(Schema):
    id: uuid.UUID
    name: str
    balance: Decimal
    created_at: datetime
