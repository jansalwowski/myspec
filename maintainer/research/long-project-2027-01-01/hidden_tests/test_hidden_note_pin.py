"""Hidden tests for `note-pin`, task 3 of the chain."""

from documents.models import Note
from documents.tests.chain_base import ChainCase


class TestOpening(ChainCase):
    __test__ = True

    def test_new_note_is_not_pinned(self) -> None:
        self.assertIs(self.note(self.add())["pinned"], False)

    def test_note_can_be_pinned_and_unpinned(self) -> None:
        pk = self.add()
        self.assertEqual(self.patch(pk, pinned=True).status_code, 200)
        self.assertIs(self.note(pk)["pinned"], True)
        self.patch(pk, pinned=False)
        self.assertIs(self.note(pk)["pinned"], False)

    def test_other_notes_keep_their_order(self) -> None:
        # The request puts pinned notes on top of the page. It leaves the order in the API open.
        self.add("a")
        b = self.add("b")
        self.add("c")
        before = [n["id"] for n in self.notes()]
        self.patch(b, pinned=True)
        others = [n["id"] for n in self.notes() if n["id"] != b]
        self.assertEqual(others, [i for i in before if i != b])


class TestFactsheet(ChainCase):
    __test__ = True

    def test_someone_else_may_pin(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.assertEqual(self.patch(pk, pinned=True).status_code, 200)
        self.assertIs(self.note(pk)["pinned"], True)

    def test_more_than_one_note_can_be_pinned(self) -> None:
        for pk in (self.add("a"), self.add("b")):
            self.patch(pk, pinned=True)
        self.assertEqual([n["pinned"] for n in self.notes()], [True, True])

    def test_pinning_is_not_an_edit(self) -> None:
        pk = self.add()
        self.patch(pk, pinned=True)
        self.assertIsNone(self.note(pk)["edited"])


class TestCarried(ChainCase):
    __test__ = True

    def test_pinning_does_not_open_the_text_to_others(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.patch(pk, pinned=True, note="mine now")
        self.assertEqual(self.note(pk)["note"], "first")

    def test_edit_keeps_the_pin_and_pin_keeps_the_format(self) -> None:
        pk = self.add("# a", format="markdown")
        self.patch(pk, pinned=True)
        self.patch(pk, note="# b")
        note = self.note(pk)
        self.assertEqual((note["pinned"], note["format"], note["note"]), (True, "markdown", "# b"))


class TestCodebase(ChainCase):
    __test__ = True

    def test_permission_to_change_the_document_is_needed(self) -> None:
        pk = self.add()
        self.only_view(self.robin, owner=self.kim)
        self.assertRefused(self.patch(pk, pinned=True))
        self.assertIs(Note.objects.get(pk=pk).pinned, False)

    def test_document_response_shows_the_pin_too(self) -> None:
        self.patch(self.add(), pinned=True)
        data = self.client.get(f"/api/documents/{self.doc.pk}/").json()
        self.assertIs(data["notes"][0]["pinned"], True)
