"""Hidden tests for `note-edit`, task 2 of the chain."""

from documents.models import Note
from documents.tests.chain_base import ChainCase
from paperless_testing.factories import DocumentFactory


class TestOpening(ChainCase):
    __test__ = True

    def test_text_changes_and_the_note_keeps_its_id(self) -> None:
        pk = self.add("frist")
        response = self.patch(pk, note="first")
        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual([(n["id"], n["note"]) for n in self.notes()], [(pk, "first")])

    def test_answer_is_the_list_of_notes(self) -> None:
        pk = self.add()
        self.assertEqual(self.patch(pk, note="second").json()[0]["note"], "second")

    def test_edited_is_empty_until_the_first_edit(self) -> None:
        pk = self.add()
        self.assertIsNone(self.note(pk)["edited"])
        created = self.note(pk)["created"]
        self.patch(pk, note="second")
        self.assertIsNotNone(self.note(pk)["edited"])
        self.assertEqual(self.note(pk)["created"], created)


class TestFactsheet(ChainCase):
    __test__ = True

    def test_only_the_author_may_edit(self) -> None:
        pk = self.add()
        self.as_user(self.kim)
        self.assertRefused(self.patch(pk, note="mine now"))
        self.assertEqual(self.note(pk)["note"], "first")

    def test_note_without_an_author_can_be_edited(self) -> None:
        pk = Note.objects.create(note="old", document=self.doc).pk
        self.assertEqual(self.patch(pk, note="new").status_code, 200)
        self.assertEqual(self.note(pk)["note"], "new")

    def test_empty_text_is_refused(self) -> None:
        pk = self.add()
        self.assertRefused(self.patch(pk, note="  "))
        self.assertEqual(self.note(pk)["note"], "first")


class TestCarried(ChainCase):
    __test__ = True

    def test_edit_without_format_keeps_the_format(self) -> None:
        plain, markdown = self.add("# a"), self.add("# b", format="markdown")
        self.patch(plain, note="# c")
        self.patch(markdown, note="# d")
        self.assertEqual(self.note(plain)["format"], "plain")
        self.assertEqual(self.note(markdown)["format"], "markdown")

    def test_search_finds_the_new_text_and_not_the_old(self) -> None:
        pk = self.add("zebra")
        self.patch(pk, note="giraffe")
        count = lambda word: self.client.get(f"/api/documents/?query=notes.note:{word}").json()["count"]
        self.assertEqual((count("giraffe"), count("zebra")), (1, 0))


class TestCodebase(ChainCase):
    __test__ = True

    def test_permission_to_change_the_document_is_needed(self) -> None:
        pk = self.add()
        self.only_view(self.robin, owner=self.kim)
        self.assertRefused(self.patch(pk, note="second"))
        self.assertEqual(Note.objects.get(pk=pk).note, "first")

    def test_note_of_another_document_is_not_found(self) -> None:
        pk = self.add()
        other = DocumentFactory()
        self.assertEqual(self.patch(pk, doc=other, note="second").status_code, 404)
        self.assertEqual(self.note(pk)["note"], "first")

    def test_edit_is_in_the_history_of_the_document(self) -> None:
        pk = self.add()
        history = lambda: len(self.client.get(f"/api/documents/{self.doc.pk}/history/").json())
        before = history()
        self.patch(pk, note="second")
        self.assertGreater(history(), before)
