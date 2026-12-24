from decimal import Decimal
from ninja import Schema


class DashboardSummaryOut(Schema):
    # Sums over every record, so not bound by the limit on a single amount.
    total_balance: Decimal
    goals_total_target: Decimal
    goals_total_current: Decimal
    budgets_total_limit: Decimal
    budgets_total_spent: Decimal
