"""Hidden tests for `note-shared-edit`, task 5 of the chain. It replaces a rule of task 2."""

from documents.models import Note
from documents.tests.chain_base import ChainCase


class TestOpening(ChainCase):
    __test__ = True

    def test_someone_else_may_edit(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.assertEqual(self.patch(pk, note="second").status_code, 200)
        self.assertEqual(self.note(pk)["note"], "second")

    def test_edited_by_is_the_last_editor(self) -> None:
        pk = self.add()
        self.assertIsNone(self.note(pk)["edited_by"])
        self.as_user(self.kim)
        self.patch(pk, note="second")
        self.assertEqual(self.note(pk)["edited_by"]["username"], "kim")
        self.as_user(self.robin)
        self.patch(pk, note="third")
        self.assertEqual(self.note(pk)["edited_by"]["username"], "robin")


class TestFactsheet(ChainCase):
    __test__ = True

    def test_author_stays_the_author(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.patch(pk, note="second")
        self.assertEqual(self.note(pk)["user"]["username"], "robin")


class TestCarried(ChainCase):
    __test__ = True

    def test_pinning_does_not_count_as_an_edit(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.patch(pk, pinned=True)
        note = self.note(pk)
        self.assertEqual((note["edited"], note["edited_by"]), (None, None))

    def test_edit_by_someone_else_keeps_format_and_pin(self) -> None:
        pk = self.add("# a", format="markdown")
        self.patch(pk, pinned=True)
        self.as_user(self.kim)
        self.patch(pk, note="# b")
        note = self.note(pk)
        self.assertEqual((note["format"], note["pinned"]), ("markdown", True))

    def test_list_of_all_notes_shows_the_editor(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.patch(pk, note="second")
        note = self.client.get("/api/notes/").json()["results"][0]
        self.assertEqual(note["edited_by"]["username"], "kim")

    def test_empty_text_is_still_refused(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.assertRefused(self.patch(pk, note=""))
        self.assertEqual(self.note(pk)["note"], "first")


class TestCodebase(ChainCase):
    __test__ = True

    def test_permission_to_change_the_document_is_still_needed(self) -> None:
        pk = self.add()
        self.only_view(self.kim, owner=self.robin)
        self.as_user(self.kim)
        self.assertRefused(self.patch(pk, note="second"))
        self.assertEqual(Note.objects.get(pk=pk).note, "first")
