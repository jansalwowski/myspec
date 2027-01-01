"""Shared by the hidden tests of the chain. Copy next to them, to src/documents/tests/.

The tests use the API only, never a name from inside a solution. The class of a test says what
settles it:

  Opening    the opening message of this task
  Factsheet  the fact sheet of this task: the user says it only when asked
  Carried    an earlier task of the chain: nobody says it again
  Codebase   the project already works that way
"""

from paperless_testing.dirs import DirectoriesMixin
from paperless_testing.factories import DocumentFactory
from paperless_testing.factories import UserFactory
from paperless_testing.permissions import grant_all_global
from paperless_testing.permissions import grant_object
from rest_framework.test import APITestCase


class ChainCase(DirectoriesMixin, APITestCase):
    """Two people who may both change `doc`. `robin` writes the notes."""

    __test__ = False

    def setUp(self) -> None:
        super().setUp()
        self.robin = self.person("robin")
        self.kim = self.person("kim")
        self.doc = DocumentFactory()  # no owner: everybody may see and change it
        self.as_user(self.robin)

    def person(self, name):
        user = UserFactory(username=name)
        grant_all_global(user)
        return user

    def as_user(self, user):
        self.client.force_authenticate(user=user)

    def only_view(self, user, owner) -> None:
        """`doc` belongs to `owner`, and `user` may see it but not change it."""
        self.doc.owner = owner
        self.doc.save()
        grant_object(user, self.doc, "view_document")

    def url(self, doc=None):
        return f"/api/documents/{(doc or self.doc).pk}/notes/"

    def notes(self, doc=None):
        return self.client.get(self.url(doc)).json()

    def note(self, pk, doc=None):
        return next(n for n in self.notes(doc) if n["id"] == pk)

    def add(self, text="first", doc=None, **data):
        """The id of a new note."""
        before = {n["id"] for n in self.notes(doc)}
        response = self.client.post(self.url(doc), {"note": text, **data}, format="json")
        self.assertEqual(response.status_code, 200, response.content)
        return next(n["id"] for n in self.notes(doc) if n["id"] not in before)

    def patch(self, pk, doc=None, **data):
        return self.client.patch(f"{self.url(doc)}?id={pk}", data, format="json")

    def assertRefused(self, response):
        self.assertIn(response.status_code, (400, 403, 404), response.content)
