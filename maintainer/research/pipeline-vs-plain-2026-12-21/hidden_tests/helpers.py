import re


def rows(result):
    """Parse `list` output into {id: (is_done, text)}."""
    found = {}
    for line in result.text.splitlines():
        m = re.match(r"\s*#?(\d+)\b\D", line)
        if m:
            found[int(m.group(1))] = (bool(re.search(r"\[[xX✓✔]\]|✓|✔", line)), line)
    return found


def assert_v1_kept(result, v1_rows):
    got = rows(result)
    for todo_id, title, done in v1_rows:
        assert todo_id in got, f"todo {todo_id} is missing:\n{result.text}"
        assert title in got[todo_id][1]
        assert got[todo_id][0] == bool(done), f"todo {todo_id} changed its done state"
