import sqlite3
from pathlib import Path

from jot import db

FIXTURES = Path(__file__).parent / "fixtures"


def test_new_database_has_current_version(db_file):
    conn = db.connect()
    assert conn.execute("PRAGMA user_version").fetchone()[0] == db.SCHEMA_VERSION


def test_migrate_keeps_existing_rows(db_file):
    old = sqlite3.connect(db_file)
    old.executescript((FIXTURES / "v1.sql").read_text(encoding="utf-8"))
    old.close()

    todos = db.list_todos(db.connect())

    assert len(todos) == 20
    assert todos[0].title == "Buy milk"
    assert sum(t.done for t in todos) == 5


def test_mark_done_reports_unknown_id(db_file):
    assert db.mark_done(db.connect(), 99) is False
