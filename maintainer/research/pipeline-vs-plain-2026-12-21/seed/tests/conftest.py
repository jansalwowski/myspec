import pytest


@pytest.fixture
def db_file(tmp_path, monkeypatch):
    path = tmp_path / "jot.db"
    monkeypatch.setenv("JOT_DB", str(path))
    return path
