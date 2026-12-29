from datetime import date, datetime, timezone
from decimal import Decimal

from app import clock
from app.reports.monthly import report_month, total_with_tax


def test_january_covers_december():
    assert report_month(date(2026, 1, 5)) == (2025, 12)


def test_month_follows_the_company_time_zone(monkeypatch):
    class Frozen(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 9, 30, 22, 30, tzinfo=timezone.utc).astimezone(tz)

    monkeypatch.setattr(clock, "datetime", Frozen)
    assert report_month() == (2026, 9)


def test_tax_is_rounded_per_line():
    assert total_with_tax([Decimal("0.02")] * 3, Decimal("0.23")) == Decimal("0.06")
