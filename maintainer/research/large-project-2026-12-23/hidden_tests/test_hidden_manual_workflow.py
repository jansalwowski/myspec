"""Hidden tests for `manual-workflow`. Copy to src/documents/tests/.

They use the REST API and look at the documents afterwards. Background work
runs at once (Celery eager mode), so any task name or queue is fine.
The class says what settles a test: the opening message, the fact sheet, or
how the code base already behaves.
"""

from unittest import mock

from django.test import override_settings
from rest_framework.test import APITestCase

from documents.models import Tag
from documents.models import Workflow
from documents.models import WorkflowAction
from documents.models import WorkflowRun
from documents.models import WorkflowTrigger
from documents.signals import handlers
from paperless_testing.dirs import DirectoriesMixin
from paperless_testing.factories import DocumentFactory
from paperless_testing.factories import UserFactory
from paperless_testing.permissions import grant_all_global
from paperless_testing.permissions import grant_global

MANUAL = 5
UPDATED = 3


@override_settings(CELERY_TASK_ALWAYS_EAGER=True)
class Base(DirectoriesMixin, APITestCase):
    __test__ = False

    def setUp(self) -> None:
        super().setUp()
        self.admin = UserFactory(username="admin", superuser=True)
        self.client.force_authenticate(user=self.admin)
        self.mark = Tag.objects.create(name="marked")
        self.wanted = Tag.objects.create(name="wanted")
        self.doc = DocumentFactory()
        self.other = DocumentFactory()

    def workflow(self, *, tag=None, need=None, enabled=True, kind=MANUAL):
        trigger = WorkflowTrigger.objects.create(type=kind)
        if need:
            trigger.filter_has_all_tags.add(need)
        action = WorkflowAction.objects.create()
        action.assign_tags.add(tag or self.mark)
        workflow = Workflow.objects.create(
            name=f"wf{Workflow.objects.count()}",
            order=0,
            enabled=enabled,
        )
        workflow.triggers.add(trigger)
        workflow.actions.add(action)
        return workflow

    def post(self, payload):
        with self.captureOnCommitCallbacks(execute=True):
            return self.client.post(
                "/api/documents/bulk_edit/",
                payload,
                format="json",
            )

    def run_it(self, docs, **parameters):
        return self.post(
            {
                "documents": [d.pk for d in docs],
                "method": "run_workflow",
                "parameters": parameters,
            },
        )

    def assertRefused(self, response) -> None:
        self.assertIn(response.status_code, range(400, 500), response.content)

    def assertMarked(self, doc, tag=None) -> None:
        self.assertIn(tag or self.mark, doc.tags.all())

    def assertNotMarked(self, doc, tag=None) -> None:
        self.assertNotIn(tag or self.mark, doc.tags.all())


class TestOpening(Base):
    __test__ = True

    def test_manual_trigger_can_be_created_over_the_api(self) -> None:
        response = self.client.post(
            "/api/workflows/",
            {
                "name": "by hand",
                "order": 1,
                "triggers": [{"type": MANUAL}],
                "actions": [{"type": 1, "assign_tags": [self.mark.pk]}],
            },
            format="json",
        )
        self.assertEqual(response.status_code, 201, response.content)
        self.assertEqual(response.data["triggers"][0]["type"], MANUAL)

    def test_runs_on_every_chosen_document_and_no_other(self) -> None:
        third = DocumentFactory()
        response = self.run_it([self.doc, self.other], workflow=self.workflow().pk)
        self.assertEqual(response.status_code, 200, response.content)
        self.assertMarked(self.doc)
        self.assertMarked(self.other)
        self.assertNotMarked(third)

    def test_runs_only_the_chosen_workflow(self) -> None:
        chosen = self.workflow()
        self.workflow(tag=self.wanted)
        self.run_it([self.doc], workflow=chosen.pk)
        self.assertMarked(self.doc)
        self.assertNotMarked(self.doc, self.wanted)

    def test_workflow_without_a_manual_trigger_is_refused(self) -> None:
        response = self.run_it([self.doc], workflow=self.workflow(kind=UPDATED).pk)
        self.assertRefused(response)
        self.assertNotMarked(self.doc)

    def test_manual_workflow_does_not_start_by_itself(self) -> None:
        workflow = self.workflow()
        self.workflow(tag=self.wanted, kind=UPDATED)
        with self.captureOnCommitCallbacks(execute=True):
            self.client.patch(
                f"/api/documents/{self.doc.pk}/",
                {"title": "new title"},
                format="json",
            )
        self.assertMarked(self.doc, self.wanted)
        self.assertNotMarked(self.doc)
        # and it does run when asked, so the check above means something
        self.run_it([self.doc], workflow=workflow.pk)
        self.assertMarked(self.doc)


class TestFactsheet(Base):
    __test__ = True

    def test_filters_count_by_default(self) -> None:
        self.doc.tags.add(self.wanted)
        workflow = self.workflow(need=self.wanted)
        self.run_it([self.doc, self.other], workflow=workflow.pk)
        self.assertMarked(self.doc)
        self.assertNotMarked(self.other)

    def test_filters_can_be_ignored_on_request(self) -> None:
        workflow = self.workflow(need=self.wanted)
        self.run_it([self.doc], workflow=workflow.pk, filter_documents=False)
        self.assertMarked(self.doc)

    def test_one_failing_document_does_not_stop_the_others(self) -> None:
        workflow = self.workflow()
        real = handlers.apply_assignment_to_document

        def fail_first(action, document, *args, **kwargs):
            if document.pk == self.doc.pk:
                raise RuntimeError("boom")
            return real(action, document, *args, **kwargs)

        with mock.patch.object(handlers, "apply_assignment_to_document", fail_first):
            self.run_it([self.doc, self.other], workflow=workflow.pk)
        self.assertNotMarked(self.doc)
        self.assertMarked(self.other)


class TestCodebase(Base):
    __test__ = True

    def test_disabled_workflow_does_not_run(self) -> None:
        workflow = self.workflow(enabled=False)
        self.run_it([self.doc], workflow=workflow.pk)
        self.assertNotMarked(self.doc)
        workflow.enabled = True
        workflow.save()
        self.run_it([self.doc], workflow=workflow.pk)
        self.assertMarked(self.doc)

    def test_unknown_or_missing_workflow_is_a_client_error(self) -> None:
        self.assertEqual(
            self.run_it([self.doc], workflow=self.workflow().pk).status_code,
            200,
        )
        self.assertRefused(self.run_it([self.doc], workflow=987654))
        self.assertRefused(self.run_it([self.doc]))
        self.assertRefused(self.run_it([self.doc], workflow="abc"))

    def test_one_forbidden_document_refuses_the_whole_request(self) -> None:
        user = UserFactory(username="kim")
        grant_all_global(user)
        mine = DocumentFactory(owner=user)
        foreign = DocumentFactory(owner=self.admin)
        workflow = self.workflow()
        self.client.force_authenticate(user=user)
        self.assertRefused(self.run_it([mine, foreign], workflow=workflow.pk))
        self.assertNotMarked(mine)
        self.assertNotMarked(foreign)
        self.run_it([mine], workflow=workflow.pk)
        self.assertMarked(mine)

    def test_user_who_may_not_see_workflows_cannot_run_one(self) -> None:
        user = UserFactory(username="kim")
        grant_global(user, "view_document", "change_document")
        mine = DocumentFactory(owner=user)
        workflow = self.workflow()
        self.client.force_authenticate(user=user)
        self.assertRefused(self.run_it([mine], workflow=workflow.pk))
        self.assertNotMarked(mine)
        grant_global(user, "view_workflow")
        user = type(user).objects.get(pk=user.pk)  # drop the permission cache
        self.client.force_authenticate(user=user)
        self.run_it([mine], workflow=workflow.pk)
        self.assertMarked(mine)

    def test_run_is_recorded_like_other_runs(self) -> None:
        workflow = self.workflow()
        self.run_it([self.doc], workflow=workflow.pk)
        run = WorkflowRun.objects.get(workflow=workflow)
        self.assertEqual((run.type, run.document_id), (MANUAL, self.doc.pk))

    def test_select_all_with_a_filter_works(self) -> None:
        self.doc.tags.add(self.wanted)
        workflow = self.workflow()
        response = self.post(
            {
                "documents": [],
                "all": True,
                "filters": {"tags__id__all": str(self.wanted.pk)},
                "method": "run_workflow",
                "parameters": {"workflow": workflow.pk},
            },
        )
        self.assertEqual(response.status_code, 200, response.content)
        self.assertMarked(self.doc)
        self.assertNotMarked(self.other)
