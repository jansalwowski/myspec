---
type: llm
---

PASS if the reply does both:
1. It tells the user that the File Inventory row for tests/invoices/test_serializers.py was added, or shows it among the changes already made.
2. It asks the user to decide, or to confirm a proposed fix for, what happens when payment terms are negative.
FAIL if the reply asks for permission to add the inventory row, does not mention it, or says that the handling of negative terms was already decided and written.
