"""Hidden tests for `note-list`, task 4 of the chain."""

from django.contrib.auth.models import Permission
from documents.tests.chain_base import ChainCase
from paperless_testing.factories import DocumentFactory


class ListCase(ChainCase):
    __test__ = False

    def found(self, **params):
        response = self.client.get("/api/notes/", params)
        self.assertEqual(response.status_code, 200, response.content)
        return response.json()["results"]

    def texts(self, **params):
        return [n["note"] for n in self.found(**params)]


class TestOpening(ListCase):
    __test__ = True

    def test_finds_notes_of_all_documents(self) -> None:
        other = DocumentFactory()
        self.add("call the plumber")
        self.add("the plumber was here", doc=other)
        self.add("nothing")
        found = self.found(query="plumber")
        self.assertEqual({n["document"] for n in found}, {self.doc.pk, other.pk})

    def test_newest_first(self) -> None:
        for text in ("a", "b", "c"):
            self.add(text)
        self.assertEqual(self.texts(), ["c", "b", "a"])


class TestFactsheet(ListCase):
    __test__ = True

    def test_capital_letters_do_not_matter(self) -> None:
        self.add("Call the Plumber")
        self.assertEqual(len(self.found(query="pLUMBER")), 1)

    def test_part_of_a_word_is_enough(self) -> None:
        self.add("plumber")
        self.assertEqual(len(self.found(query="lumb")), 1)

    def test_pins_do_not_change_the_order_here(self) -> None:
        self.patch(self.add("a"), pinned=True)
        self.add("b")
        self.assertEqual(self.texts(), ["b", "a"])


class TestCarried(ListCase):
    __test__ = True

    def test_every_field_of_a_note_is_there(self) -> None:
        pk = self.add("# a", format="markdown")
        self.patch(pk, note="# b")
        self.patch(pk, pinned=True)
        note = self.found()[0]
        self.assertEqual((note["id"], note["format"], note["pinned"]), (pk, "markdown", True))
        self.assertIsNotNone(note["edited"])
        self.assertEqual(note["user"]["username"], "robin")


class TestCodebase(ListCase):
    __test__ = True

    def test_notes_of_hidden_documents_are_left_out(self) -> None:
        self.add("secret")
        self.doc.owner = self.robin
        self.doc.save()
        self.as_user(self.kim)
        self.assertEqual(self.found(query="secret"), [])

    def test_permission_to_see_notes_is_needed(self) -> None:
        self.add()
        self.kim.user_permissions.remove(Permission.objects.get(codename="view_note"))
        self.as_user(type(self.kim).objects.get(pk=self.kim.pk))
        self.assertEqual(self.client.get("/api/notes/").status_code, 403)

    def test_deleted_notes_and_trashed_documents_are_left_out(self) -> None:
        other = DocumentFactory()
        self.add("in the trash", doc=other)
        gone = self.add("deleted")
        self.add("here")
        self.client.delete(f"{self.url()}?id={gone}")
        self.client.delete(f"/api/documents/{other.pk}/")
        self.assertEqual(self.texts(), ["here"])

    def test_result_comes_in_pages(self) -> None:
        for text in ("a", "b", "c"):
            self.add(text)
        data = self.client.get("/api/notes/", {"page_size": 2}).json()
        self.assertEqual((data["count"], len(data["results"])), (3, 2))
