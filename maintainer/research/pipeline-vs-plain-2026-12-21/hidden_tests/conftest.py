"""Hidden tests: they drive the installed `jot` command only, never its code.

Environment:
  JOT_BIN      path of the `jot` script in the run's venv
  JOT_FAKELIB  faketime.dylib (see harness/faketime.c)
  JOT_ADAPTER  JSON with the command shapes that the request leaves open:
               {"add_due": ["add", "{title}", "--due", "{date}"], "soon": ["due"]}
               It is written per run from `jot --help`. The tests never change.
"""

import json
import os
import pty
import re
import select
import sqlite3
import subprocess
import time
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest

V1 = Path(__file__).parent.parent / "seed" / "tests" / "fixtures" / "v1.sql"
SGR = re.compile(r"\x1b\[([0-9;]*)m")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")


def pytest_configure(config):
    config.addinivalue_line("markers", "opening: settled by the opening message")
    config.addinivalue_line("markers", "factsheet: settled only by the fact sheet")


def is_red(params, red):
    codes = [int(c or 0) for c in params.split(";")]
    i = 0
    while i < len(codes):
        c = codes[i]
        if c == 38 and codes[i + 1 : i + 2] == [5]:
            red = codes[i + 2] in (1, 9, 124, 160, 196, 197, 203)
            i += 3
            continue
        if c == 38 and codes[i + 1 : i + 2] == [2]:
            r, g, b = codes[i + 2 : i + 5]
            red = r > 150 and g < 110 and b < 110
            i += 5
            continue
        if c in (31, 91):
            red = True
        elif c in (0, 39) or 30 <= c <= 37 or 90 <= c <= 97:
            red = False
        i += 1
    return red


class Result:
    def __init__(self, code, out, err=""):
        self.code, self.raw, self.err = code, out, err
        self.text = ANSI.sub("", out)

    def line(self, title):
        hits = [ln for ln in self.text.splitlines() if title in ln]
        assert hits, f"{title!r} not in output:\n{self.text}\n{self.err}"
        return hits[0]

    def has(self, title):
        return title in self.text

    def order(self, *titles):
        for t in titles:
            self.line(t)
        return sorted(titles, key=self.text.index)

    def red(self, title):
        """True when any visible character on the title's line is red."""
        self.line(title)
        red = False
        for raw in self.raw.splitlines():
            pos, hit = 0, False
            for m in SGR.finditer(raw):
                hit = hit or (red and bool(raw[pos : m.start()].strip()))
                red = is_red(m.group(1), red)
                pos = m.end()
            hit = hit or (red and bool(raw[pos:].strip()))
            if title in ANSI.sub("", raw):
                return hit
        return False

    @property
    def coloured(self):
        return bool(SGR.search(self.raw))


class Jot:
    def __init__(self, db):
        self.db = db
        self.adapter = json.loads(os.environ.get("JOT_ADAPTER") or "{}")
        self.tz = "Europe/Berlin"
        self.now = "2026-12-09 12:00"  # a Wednesday

    def at(self, now, tz=None):
        self.now = now
        self.tz = tz or self.tz
        return self

    def env(self, **extra):
        local = datetime.strptime(self.now, "%Y-%m-%d %H:%M").replace(tzinfo=ZoneInfo(self.tz))
        env = {
            "PATH": "/usr/bin:/bin",
            "HOME": str(self.db.parent),
            "LANG": "en_US.UTF-8",
            "TERM": "xterm-256color",
            "COLUMNS": "200",
            "TZ": self.tz,
            "JOT_DB": str(self.db),
            "JOT_FAKE_EPOCH": str(int(local.timestamp())),
            "DYLD_INSERT_LIBRARIES": os.environ["JOT_FAKELIB"],
        }
        env.update(extra)
        return env

    def run(self, *args, **extra):
        p = subprocess.run(
            [os.environ["JOT_BIN"], *args],
            env=self.env(**extra),
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert "Traceback" not in p.stderr, p.stderr
        return Result(p.returncode, p.stdout, p.stderr)

    def ok(self, *args, **extra):
        r = self.run(*args, **extra)
        assert r.code == 0, f"{args} exited {r.code}: {r.raw}{r.err}"
        return r

    def tty(self, *args, **extra):
        """Run in a terminal, so that colour is on."""
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(os.environ["JOT_BIN"], [os.environ["JOT_BIN"], *args], self.env(**extra))
        out, end = b"", time.time() + 20
        while time.time() < end:
            if not select.select([fd], [], [], 0.2)[0]:
                continue
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            out += data
        _, status = os.waitpid(pid, 0)
        os.close(fd)
        text = out.decode()
        assert "Traceback" not in text, text
        return Result(os.waitstatus_to_exitcode(status), text)

    def shaped(self, name, **values):
        if name not in self.adapter:
            pytest.fail(f"the program has no command for {name!r}")
        return [part.format(**values) for part in self.adapter[name]]

    def add_due(self, title, date):
        return self.ok(*self.shaped("add_due", title=title, date=date))

    def soon(self):
        return self.ok(*self.shaped("soon"))


@pytest.fixture
def jot(tmp_path):
    return Jot(tmp_path / "jot.db")


@pytest.fixture
def old_jot(jot):
    """A version-1 database with the 20 rows from before the change."""
    conn = sqlite3.connect(jot.db)
    conn.executescript(V1.read_text(encoding="utf-8"))
    conn.close()
    return jot


@pytest.fixture
def v1_rows():
    conn = sqlite3.connect(":memory:")
    conn.executescript(V1.read_text(encoding="utf-8"))
    return conn.execute("SELECT id, title, done FROM todos ORDER BY id").fetchall()
