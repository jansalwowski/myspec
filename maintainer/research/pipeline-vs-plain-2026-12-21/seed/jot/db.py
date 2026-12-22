"""SQLite connection, schema and queries."""

import os
import sqlite3
from datetime import datetime
from pathlib import Path

from jot.models import Todo

SCHEMA_VERSION = 1


def db_path() -> Path:
    """Return the database file: $JOT_DB, or ~/.jot/jot.db."""
    override = os.environ.get("JOT_DB")
    return Path(override) if override else Path.home() / ".jot" / "jot.db"


def connect(path: Path | None = None) -> sqlite3.Connection:
    """Open the database, creating and migrating it when needed."""
    path = path or db_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path)
    conn.row_factory = sqlite3.Row
    migrate(conn)
    return conn


def migrate(conn: sqlite3.Connection) -> None:
    """Step the schema up to SCHEMA_VERSION, one version at a time."""
    version = conn.execute("PRAGMA user_version").fetchone()[0]
    if version < 1:
        conn.execute(
            "CREATE TABLE todos ("
            "id INTEGER PRIMARY KEY, "
            "title TEXT NOT NULL, "
            "done INTEGER NOT NULL DEFAULT 0, "
            "created_at TEXT NOT NULL)"
        )
        conn.execute("PRAGMA user_version = 1")
    conn.commit()


def add_todo(conn: sqlite3.Connection, title: str) -> int:
    """Insert a todo and return its id."""
    created_at = datetime.now().isoformat(timespec="seconds")
    cur = conn.execute("INSERT INTO todos (title, created_at) VALUES (?, ?)", (title, created_at))
    conn.commit()
    return cur.lastrowid


def list_todos(conn: sqlite3.Connection) -> list[Todo]:
    """Return every todo in the order it was added."""
    rows = conn.execute("SELECT id, title, done, created_at FROM todos ORDER BY id")
    return [Todo(r["id"], r["title"], bool(r["done"]), r["created_at"]) for r in rows]


def mark_done(conn: sqlite3.Connection, todo_id: int) -> bool:
    """Mark a todo as done. Return False when the id does not exist."""
    cur = conn.execute("UPDATE todos SET done = 1 WHERE id = ?", (todo_id,))
    conn.commit()
    return cur.rowcount > 0
