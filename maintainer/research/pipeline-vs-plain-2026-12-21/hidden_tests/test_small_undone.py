import pytest
from helpers import assert_v1_kept, rows

pytestmark = pytest.mark.opening


def test_undone_reopens(jot):
    jot.ok("add", "Buy bread")
    jot.ok("done", "1")
    assert rows(jot.ok("list"))[1][0] is True
    jot.ok("undone", "1")
    assert rows(jot.ok("list"))[1][0] is False


def test_undone_touches_only_that_todo(jot):
    for title in ("one", "two", "three"):
        jot.ok("add", title)
    for i in "123":
        jot.ok("done", i)
    jot.ok("undone", "2")
    assert {i: r[0] for i, r in rows(jot.ok("list")).items()} == {1: True, 2: False, 3: True}


def test_unknown_id_behaves_like_done(jot):
    jot.ok("add", "Buy bread")
    done, undone = jot.run("done", "99"), jot.run("undone", "99")
    assert undone.code == done.code == 1
    assert undone.raw == done.raw
    assert undone.err == done.err


def test_undone_then_done_again(jot):
    jot.ok("add", "Buy bread")
    jot.ok("done", "1")
    jot.ok("undone", "1")
    jot.ok("done", "1")
    assert rows(jot.ok("list"))[1][0] is True


def test_existing_todos(old_jot, v1_rows):
    old_jot.ok("undone", "2")
    expected = [(i, t, 0 if i == 2 else d) for i, t, d in v1_rows]
    assert_v1_kept(old_jot.ok("list"), expected)
