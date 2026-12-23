from datetime import date, datetime
from zoneinfo import ZoneInfo

COMPANY_ZONE = ZoneInfo("Europe/Warsaw")


def today() -> date:
    """Today's date in the company's time zone. The servers run in UTC."""
    return datetime.now(COMPANY_ZONE).date()
