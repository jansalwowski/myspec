from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from app import clock

CENT = Decimal("0.01")


def report_month(today: date | None = None) -> tuple[int, int]:
    """The month the report covers: the one before today's month."""
    day = today or clock.today()
    return (day.year - 1, 12) if day.month == 1 else (day.year, day.month - 1)


def total_with_tax(lines: list[Decimal], rate: Decimal) -> Decimal:
    """Tax is rounded per line, as the accountants book it."""
    return sum((line + (line * rate).quantize(CENT, ROUND_HALF_UP) for line in lines), Decimal(0))
