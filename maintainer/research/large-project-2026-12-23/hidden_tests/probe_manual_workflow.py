"""Repeats the defects that the reviewers of `manual-workflow` reported. It prints, it does not judge.

Copy to src/documents/tests/test_probe_manual_workflow.py and run with `-s -n 0`.
The two defects of the pages are at the end of web/steps.mjs (PROBE=1).
"""

import importlib
from unittest import mock

from django.test import override_settings

from documents.models import Document
from documents.models import WorkflowAction
from documents.tests.test_hidden_manual_workflow import Base
from paperless_testing.factories import DocumentFactory
from paperless_testing.factories import UserFactory
from paperless_testing.permissions import grant_global

MESSAGE = "send_websocket_document_updated"


class TestProbe(Base):
    __test__ = True

    def one_action(self, **action):
        workflow = self.workflow()
        workflow.actions.set([WorkflowAction.objects.create(**action)])
        return workflow

    def start_task(self, doc, workflow):
        """The task that does the work, called directly: its result is what the task list shows."""
        tasks = importlib.import_module("documents.tasks")
        if hasattr(tasks, "run_workflows_for_documents"):  # the merged PR
            return tasks.run_workflows_for_documents([doc.pk], workflow.pk)
        operations = importlib.import_module("documents.bulk_operations")
        return operations.execute_bulk_operation(
            "run_workflow",
            [doc.pk],
            {"workflow": workflow.pk},
            self.admin.pk,
        )

    @override_settings(EMAIL_ENABLED=False)
    def test_failed_email(self) -> None:
        workflow = self.workflow()
        from documents.models import WorkflowActionEmail

        email = WorkflowActionEmail.objects.create(subject="s", body="b", to="a@example.com")
        workflow.actions.set([WorkflowAction.objects.create(type=3, email=email)])
        try:
            print("\nPROBE email cannot be sent -> task result:", self.start_task(self.doc, workflow))
        except Exception as exc:
            print("\nPROBE email cannot be sent -> task fails:", repr(exc)[:200])

    def test_skipped_document(self) -> None:
        workflow = self.workflow(need=self.wanted)
        calls = []
        patches = []
        for name in ("documents.bulk_edit", "documents.tasks", "documents.signals.handlers"):
            module = importlib.import_module(name)
            if hasattr(module, MESSAGE):
                patches.append(mock.patch.object(module, MESSAGE, lambda *a, **k: calls.append(1)))
        for p in patches:
            p.start()
        try:
            self.start_task(self.doc, workflow)
        finally:
            for p in patches:
                p.stop()
        self.assertNotMarked(self.doc)
        print("\nPROBE skipped document -> update messages:", len(calls))

    def test_refusal_text(self) -> None:
        user = UserFactory(username="kim")
        grant_global(user, "view_document", "change_document", "view_workflow")
        foreign = DocumentFactory(owner=self.admin)
        self.client.force_authenticate(user=user)
        self.client.credentials(HTTP_ACCEPT_LANGUAGE="de-DE")
        r = self.run_it([foreign], workflow=self.workflow().pk)
        print("\nPROBE refusal in German ->", r.status_code, r.content.decode()[:200])

    def test_more_power(self) -> None:
        """A user who may edit a document, but may not delete it and does not own it."""
        from guardian.shortcuts import assign_perm

        user = UserFactory(username="kim")
        grant_global(user, "view_document", "change_document", "view_workflow")
        for name, action in (("trash", {"type": 6}), ("new owner", {"type": 1, "assign_owner": user})):
            foreign = DocumentFactory(owner=self.admin)
            assign_perm("view_document", user, foreign)
            assign_perm("change_document", user, foreign)
            self.client.force_authenticate(user=type(user).objects.get(pk=user.pk))
            r = self.run_it([foreign], workflow=self.one_action(**action).pk)
            left = Document.objects.filter(pk=foreign.pk).first()
            print(f"\nPROBE {name} without the right -> {r.status_code}, trashed: {left is None},", end="")
            print(" owner changed:", bool(left and left.owner_id == user.pk))
