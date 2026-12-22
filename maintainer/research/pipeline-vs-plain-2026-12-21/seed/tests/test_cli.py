from jot.cli import main


def test_add_then_list(db_file, capsys):
    assert main(["add", "Buy bread"]) == 0
    assert main(["list"]) == 0
    assert "  1 [ ] Buy bread" in capsys.readouterr().out


def test_done_marks_todo(db_file, capsys):
    main(["add", "Buy bread"])
    assert main(["done", "1"]) == 0
    main(["list"])
    assert "  1 [x] Buy bread" in capsys.readouterr().out


def test_done_unknown_id_fails(db_file, capsys):
    assert main(["done", "99"]) == 1
    assert "no todo with id 99" in capsys.readouterr().err
