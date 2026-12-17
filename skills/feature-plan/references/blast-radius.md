# Blast Radius

Read from SKILL.md Step 3, for each Produces item its Blast radius line names.

Grep the codebase for its callers and consumers, including tests and loaders that read the directory by glob or `fs` rather than import, which changed-file test runs never select. When the change adds an entity or value (a country, enum member, code, record type), also grep tests and fixtures for its literal: a test that uses it as the absent or "unlisted" example breaks once it exists, or stays green only by coincidence. Put each hit in that task's Files (`Modify:`) and Touch only, or in a dedicated barrier step, so the barrier after it can pass typecheck and tests.
