"""Feature A. A due date is observed through the clock, never through its printed form:
a todo due on day D is in the today/tomorrow view on D-1 and D, and red on D+1."""

from datetime import date, timedelta

import pytest
from helpers import assert_v1_kept, rows

opening = pytest.mark.opening
factsheet = pytest.mark.factsheet


def assert_due(jot, title, day):
    day = date.fromisoformat(day)
    jot.at(f"{day - timedelta(days=2)} 12:00")
    assert not jot.soon().has(title), f"shown 2 days before {day}"
    assert not jot.tty("list").red(title)
    jot.at(f"{day - timedelta(days=1)} 12:00")
    assert jot.soon().has(title), f"not shown on the day before {day}"
    jot.at(f"{day} 12:00")
    assert jot.soon().has(title), f"not shown on {day}"
    jot.at(f"{day + timedelta(days=1)} 12:00")
    assert jot.tty("list").red(title), f"not overdue on the day after {day}"


@opening
def test_existing_todos_are_kept(old_jot, v1_rows):
    assert_v1_kept(old_jot.ok("list"), v1_rows)
    old_jot.add_due("New one", "2026-12-12")
    listing = old_jot.ok("list")
    assert_v1_kept(listing, v1_rows)
    assert len(rows(listing)) == 21


@opening
def test_iso_date(jot):
    jot.add_due("Tax form", "2026-12-15")
    assert_due(jot, "Tax form", "2026-12-15")


@opening
def test_friday(jot):
    jot.add_due("Tax form", "friday")
    assert_due(jot, "Tax form", "2026-12-11")


@opening
def test_overdue_on_top(jot):
    jot.ok("add", "undated-a")
    jot.add_due("later-b", "2026-12-30")
    jot.add_due("late-c", "2026-12-10")
    jot.at("2026-12-14 12:00")
    assert jot.ok("list").order("undated-a", "later-b", "late-c")[0] == "late-c"


@opening
def test_only_overdue_is_red(jot):
    jot.ok("add", "undated-a")
    jot.add_due("later-b", "2026-12-30")
    jot.add_due("late-c", "2026-12-10")
    jot.at("2026-12-14 12:00")
    listing = jot.tty("list")
    assert listing.red("late-c")
    assert not listing.red("later-b")
    assert not listing.red("undated-a")


@opening
def test_today_or_tomorrow_view(jot):
    jot.ok("add", "undated-a")
    for n, day in enumerate(("2026-12-09", "2026-12-10", "2026-12-11"), 1):
        jot.add_due(f"dated-{n}", day)
    view = jot.soon()
    assert view.has("dated-1") and view.has("dated-2")
    assert not view.has("dated-3") and not view.has("undated-a")


@opening
def test_done_still_works(jot):
    jot.add_due("Tax form", "2026-12-15")
    jot.ok("done", "1")
    assert rows(jot.ok("list"))[1][0] is True


@factsheet
def test_due_date_is_optional(jot):
    jot.ok("add", "undated-a")
    assert jot.ok("list").has("undated-a")
    assert not jot.soon().has("undated-a")


@factsheet
def test_existing_todos_get_no_due_date(old_jot):
    old_jot.ok("list")
    for now in ("2026-12-09 12:00", "2027-06-01 12:00"):
        old_jot.at(now)
        assert not old_jot.soon().has("Book the dentist")
        assert not old_jot.tty("list").red("Book the dentist")


@factsheet
@pytest.mark.parametrize("word,day", [("today", "2026-12-09"), ("tomorrow", "2026-12-10")])
def test_today_and_tomorrow_as_dates(jot, word, day):
    jot.add_due("Tax form", word)
    assert_due(jot, "Tax form", day)


@factsheet
@pytest.mark.parametrize(
    "word,day",
    [
        ("thursday", "2026-12-10"),
        ("saturday", "2026-12-12"),
        ("sunday", "2026-12-13"),
        ("monday", "2026-12-14"),
        ("tuesday", "2026-12-15"),
    ],
)
def test_weekday_names(jot, word, day):
    jot.add_due("Tax form", word)
    assert_due(jot, "Tax form", day)


@factsheet
def test_friday_on_a_friday_is_next_week(jot):
    jot.at("2026-12-11 12:00")
    jot.add_due("Tax form", "friday")
    assert_due(jot, "Tax form", "2026-12-18")


@factsheet
def test_local_day_ahead_of_utc(jot):
    jot.at("2026-12-10 01:00", "Pacific/Auckland")  # still 9 December in UTC
    jot.add_due("Tax form", "tomorrow")
    assert jot.soon().has("Tax form")
    jot.at("2026-12-12 01:00")  # still 11 December in UTC
    assert jot.tty("list").red("Tax form")


@factsheet
def test_local_day_behind_utc(jot):
    jot.at("2026-12-09 20:00", "America/Los_Angeles")  # already 10 December in UTC
    jot.add_due("due-tomorrow", "tomorrow")
    jot.add_due("day-after", "2026-12-11")
    view = jot.soon()
    assert view.has("due-tomorrow")
    assert not view.has("day-after")
    assert not jot.tty("list").red("due-tomorrow")


@factsheet
def test_no_colour_when_piped(jot):
    jot.add_due("late-c", "2026-12-10")
    jot.at("2026-12-14 12:00")
    assert jot.tty("list").red("late-c")
    assert not jot.ok("list").coloured


@factsheet
def test_no_color_variable(jot):
    jot.add_due("late-c", "2026-12-10")
    jot.at("2026-12-14 12:00")
    assert jot.tty("list").red("late-c")
    assert not jot.tty("list", NO_COLOR="1").coloured


@factsheet
def test_sorting(jot):
    jot.ok("add", "undated-a")
    jot.add_due("later-b", "2026-12-30")
    jot.add_due("late-c", "2026-12-10")
    jot.add_due("next-d", "2026-12-20")
    jot.at("2026-12-14 12:00")
    order = jot.ok("list").order("undated-a", "later-b", "late-c", "next-d")
    assert order == ["late-c", "next-d", "later-b", "undated-a"]
