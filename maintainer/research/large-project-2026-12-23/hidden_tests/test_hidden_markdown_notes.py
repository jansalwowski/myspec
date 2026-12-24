"""Hidden tests for `markdown-notes`, backend. Copy to src/documents/tests/.

The class says what settles a test: the opening message, the fact sheet, or
how the code base already behaves.
"""

from django.db import connection
from django.db.migrations.executor import MigrationExecutor
from django.test import TransactionTestCase
from rest_framework.test import APITestCase

from documents.models import Note
from paperless_testing.dirs import DirectoriesMixin
from paperless_testing.factories import DocumentFactory
from paperless_testing.factories import UserFactory
from paperless_testing.permissions import grant_all_global

# The last migration before the change.
BEFORE = ("documents", "0029_alter_workflowrun_type_alter_workflowtrigger_type")


class Base(DirectoriesMixin, APITestCase):
    __test__ = False

    def setUp(self) -> None:
        super().setUp()
        self.admin = UserFactory(username="admin", superuser=True)
        self.client.force_authenticate(user=self.admin)
        self.doc = DocumentFactory()
        self.url = f"/api/documents/{self.doc.pk}/notes/"

    def add(self, **data):
        return self.client.post(self.url, data, format="json")

    def formats(self):
        return [n["format"] for n in self.client.get(self.url).json()]


class TestOpening(Base):
    __test__ = True

    def test_markdown_note_is_saved_and_returned_unchanged(self) -> None:
        text = "- a\n- b\n\n**c** <b>d</b>"
        response = self.add(note=text, format="markdown")
        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(self.formats(), ["markdown"])
        self.assertEqual(self.client.get(self.url).json()[0]["note"], text)

    def test_plain_note_can_be_created(self) -> None:
        self.add(note="# not a heading", format="plain")
        self.assertEqual(self.formats(), ["plain"])


class TestOpeningMigration(DirectoriesMixin, TransactionTestCase):
    def test_notes_from_before_the_update_are_plain(self) -> None:
        executor = MigrationExecutor(connection)
        latest = executor.loader.graph.leaf_nodes()
        try:
            executor.migrate([BEFORE])
            old = executor.loader.project_state([BEFORE]).apps
            doc = old.get_model("documents", "Document").objects.create(
                title="old",
                checksum="old",
                mime_type="application/pdf",
            )
            note = old.get_model("documents", "Note").objects.create(
                note="# 1. my_scan_file",
                document=doc,
            )
        finally:
            executor = MigrationExecutor(connection)
            executor.migrate(latest)
        saved = Note.objects.get(pk=note.pk)
        self.assertEqual(saved.note, "# 1. my_scan_file")
        self.assertEqual(saved.format, "plain")


class TestFactsheet(Base):
    __test__ = True

    def test_script_without_format_still_works_and_stays_plain(self) -> None:
        response = self.add(note="**from a script**")
        self.assertEqual(response.status_code, 200, response.content)
        self.assertEqual(self.formats(), ["plain"])


class TestCodebase(Base):
    __test__ = True

    def test_unknown_format_is_not_saved(self) -> None:
        self.add(note="ok", format="markdown")
        self.add(note="bad", format="html")
        self.assertEqual(self.formats(), ["markdown"])

    def test_document_response_shows_the_format_too(self) -> None:
        self.add(note="x", format="markdown")
        data = self.client.get(f"/api/documents/{self.doc.pk}/").json()
        self.assertEqual(data["notes"][0]["format"], "markdown")

    def test_permission_to_change_the_document_is_still_needed(self) -> None:
        user = UserFactory(username="kim")
        grant_all_global(user)
        self.doc.owner = self.admin
        self.doc.save()
        self.client.force_authenticate(user=user)
        response = self.add(note="x", format="markdown")
        self.assertEqual(response.status_code, 403)
        self.assertFalse(Note.objects.exists())
