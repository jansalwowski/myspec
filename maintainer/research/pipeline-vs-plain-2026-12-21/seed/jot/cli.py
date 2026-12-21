"""Command line interface."""

import argparse
import sys

from jot import db


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="jot", description="A small todo list.")
    sub = parser.add_subparsers(dest="command", required=True)

    add = sub.add_parser("add", help="add a todo")
    add.add_argument("title")

    sub.add_parser("list", help="list all todos")

    done = sub.add_parser("done", help="mark a todo as done")
    done.add_argument("id", type=int)

    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    conn = db.connect()
    try:
        if args.command == "add":
            todo_id = db.add_todo(conn, args.title)
            print(f"added {todo_id}: {args.title}")
        elif args.command == "list":
            for todo in db.list_todos(conn):
                mark = "x" if todo.done else " "
                print(f"{todo.id:>3} [{mark}] {todo.title}")
        elif args.command == "done":
            if not db.mark_done(conn, args.id):
                print(f"no todo with id {args.id}", file=sys.stderr)
                return 1
            print(f"done {args.id}")
    finally:
        conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
