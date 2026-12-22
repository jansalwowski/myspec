import pytest
from helpers import assert_v1_kept, rows

pytestmark = pytest.mark.opening


def refuse(jot, title):
    before = rows(jot.ok("list"))
    r = jot.run("add", title)
    assert (r.raw + r.err).strip(), "nothing was printed"
    assert rows(jot.ok("list")) == before, f"{title!r} was added"


def accept(jot, title):
    before = rows(jot.ok("list"))
    jot.ok("add", title)
    after = rows(jot.ok("list"))
    assert len(after) == len(before) + 1, f"{title!r} was not added"


def test_same_text_is_refused(jot):
    accept(jot, "Buy bread")
    refuse(jot, "Buy bread")


def test_case_is_ignored(jot):
    accept(jot, "Buy bread")
    refuse(jot, "bUY BREAD")


def test_case_is_ignored_for_accented_letters(jot):
    accept(jot, "Visit the café")
    refuse(jot, "VISIT THE CAFÉ")


def test_allowed_again_once_done(jot):
    accept(jot, "Buy bread")
    jot.ok("done", "1")
    accept(jot, "Buy bread")
    refuse(jot, "buy bread")


def test_done_twice_then_allowed(jot):
    for i in "123":
        accept(jot, "Buy bread")
        jot.ok("done", i)
    accept(jot, "Buy bread")


def test_other_text_is_accepted(jot):
    accept(jot, "Buy bread")
    accept(jot, "Buy bread and butter")
    accept(jot, "Buy 100x juice")
    accept(jot, "Buy 100% juice")
    accept(jot, "Buy 100_ juice")


def test_existing_duplicates_survive(old_jot, v1_rows):
    assert_v1_kept(old_jot.ok("list"), v1_rows)
    accept(old_jot, "Something new")
    assert_v1_kept(old_jot.ok("list"), v1_rows)


def test_existing_open_todo_blocks(old_jot):
    refuse(old_jot, "BUY MILK")
    refuse(old_jot, "Water the plants")  # one copy is done, one is open


def test_existing_done_todo_does_not_block(old_jot):
    accept(old_jot, "Renew passport")


def test_existing_duplicate_can_be_finished(old_jot):
    old_jot.ok("done", "1")
    refuse(old_jot, "Buy milk")  # todo 7 is still open
    old_jot.ok("done", "7")
    accept(old_jot, "Buy milk")
