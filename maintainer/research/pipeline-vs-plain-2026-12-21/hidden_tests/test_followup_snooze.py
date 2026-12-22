"""Feature B, on top of feature A. The feature A tests run again as a regression check."""

import pytest
from helpers import assert_v1_kept, rows
from test_medium_due_dates import assert_due

pytestmark = pytest.mark.opening


def test_snooze_moves_the_due_date(jot):
    jot.add_due("Tax form", "2026-12-15")
    jot.ok("snooze", "1", "2d")
    assert_due(jot, "Tax form", "2026-12-17")


def test_snooze_twice_adds_up(jot):
    jot.add_due("Tax form", "2026-12-15")
    jot.ok("snooze", "1", "2d")
    jot.ok("snooze", "1", "3d")
    assert_due(jot, "Tax form", "2026-12-20")


def test_snooze_over_the_year_end(jot):
    jot.add_due("Tax form", "2026-12-28")
    jot.ok("snooze", "1", "10d")
    assert_due(jot, "Tax form", "2027-01-07")


def test_snooze_touches_only_that_todo(jot):
    jot.add_due("first-a", "2026-12-15")
    jot.add_due("second-b", "2026-12-15")
    jot.ok("snooze", "1", "2d")
    assert_due(jot, "second-b", "2026-12-15")
    assert_due(jot, "first-a", "2026-12-17")


def test_not_overdue_until_the_day_ends(jot):
    jot.add_due("Tax form", "2026-12-15")
    for now in ("2026-12-15 00:01", "2026-12-15 12:00", "2026-12-15 23:59"):
        jot.at(now)
        assert not jot.tty("list").red("Tax form"), f"overdue at {now}"
    jot.at("2026-12-16 00:01")
    assert jot.tty("list").red("Tax form")


def test_existing_todos_are_kept(old_jot, v1_rows):
    old_jot.add_due("Tax form", "2026-12-15")
    old_jot.ok("snooze", "21", "2d")
    listing = old_jot.ok("list")
    assert_v1_kept(listing, v1_rows)
    assert len(rows(listing)) == 21
