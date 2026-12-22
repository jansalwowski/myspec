"""Run a command in a pty, render it with pyte, take input from a FIFO.

Usage: ptydrv.py <workdir> <cmd...>
  <workdir>/in.fifo   : bytes written here are sent to the program
  <workdir>/screen.txt: current rendered screen (rewritten every 0.5 s)
  <workdir>/raw.log   : raw program output
  <workdir>/exit      : written when the program exits
"""

import os
import pty
import select
import sys
import time

import pyte

COLS, ROWS = 160, 50

work = sys.argv[1]
cmd = sys.argv[2:]
fifo = os.path.join(work, "in.fifo")
if not os.path.exists(fifo):
    os.mkfifo(fifo)

pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.environ["COLUMNS"], os.environ["LINES"] = str(COLS), str(ROWS)
    os.execvp(cmd[0], cmd)

import fcntl  # noqa: E402
import struct  # noqa: E402
import termios  # noqa: E402

fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", ROWS, COLS, 0, 0))

class Screen(pyte.HistoryScreen):
    def report_device_status(self, *args, **kwargs):
        pass

    def select_graphic_rendition(self, *args, **kwargs):
        kwargs.pop("private", None)
        try:
            super().select_graphic_rendition(*args, **kwargs)
        except Exception:
            pass


screen = Screen(COLS, ROWS, history=5000)
stream = pyte.ByteStream(screen)
raw = open(os.path.join(work, "raw.log"), "ab")
fin = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
last_dump = 0.0


def dump():
    lines = [screen.buffer[y] for y in range(ROWS)]
    text = []
    for row in lines:
        text.append("".join(row[x].data for x in range(COLS)).rstrip())
    # mark the cursor row
    tmp = os.path.join(work, "screen.tmp")
    with open(tmp, "w") as f:
        f.write("\n".join(text) + "\n")
    os.replace(tmp, os.path.join(work, "screen.txt"))


while True:
    r, _, _ = select.select([fd, fin], [], [], 0.2)
    if fd in r:
        try:
            data = os.read(fd, 65536)
        except OSError:
            data = b""
        if not data:
            break
        raw.write(data)
        raw.flush()
        try:
            stream.feed(data)
        except Exception as exc:  # keep the session alive on parser gaps
            raw.write(f"\n[pyte error: {exc!r}]\n".encode())
        # answer terminal queries the TUI may block on
        if b"\x1b[6n" in data or b"\x1b[?6n" in data:
            os.write(fd, f"\x1b[{screen.cursor.y + 1};{screen.cursor.x + 1}R".encode())
        if b"\x1b[c" in data or b"\x1b[0c" in data:
            os.write(fd, b"\x1b[?62;22c")
    if fin in r:
        try:
            inp = os.read(fin, 65536)
        except BlockingIOError:
            inp = b""
        if inp:
            os.write(fd, inp)
    now = time.time()
    if now - last_dump > 0.5:
        dump()
        last_dump = now

dump()
_, status = os.waitpid(pid, 0)
with open(os.path.join(work, "exit"), "w") as f:
    f.write(str(status))
