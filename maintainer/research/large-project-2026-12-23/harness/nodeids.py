"""Pytest plugin for score.py: write {full test id: "passed" | "failed"} to $SCORE_NODEIDS.

The summary that pytest prints cannot be parsed safely, because a test id can contain spaces.
A skipped test is left out. A file that cannot be collected counts as one failed test.
"""

import json
import os

result = {}


def pytest_runtest_logreport(report):
    if report.failed:
        result[report.nodeid] = "failed"
    elif report.when == "call" and report.passed:
        result.setdefault(report.nodeid, "passed")


def pytest_collectreport(report):
    if report.failed:
        result[report.nodeid] = "failed"


def pytest_sessionfinish(session):
    if not hasattr(session.config, "workerinput"):  # with xdist, only the main process writes
        with open(os.environ["SCORE_NODEIDS"], "w") as f:
            json.dump(result, f)
