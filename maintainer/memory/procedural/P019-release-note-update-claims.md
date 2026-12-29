---
id: P019
type: procedural
hook: "release notes, Upgrading section, what update does to project files, overwrite, marker-merge, pinned"
polarity: positive
feature: ""
created: 2026-12-29
validated: 2026-12-29
validation_count: 1
triggers: ["release notes", "Upgrading section", "framework-files changed", "/myspec:update replaces"]
not_for: ["the PR list that GitHub generates"]
anchors: [{file: "skills/update/SKILL.md", pattern: "^### Step 3: Apply Updates"}]
related: ["P006"]
---

# Check release note claims about /myspec:update against the skill

## Procedure (Do This)
1. List the changed files: `git diff --stat {last_tag}..HEAD -- framework-files`.
2. Look up each file's `type` in `framework-files/manifest.json`.
3. Describe the effect from Step 3 of `skills/update/SKILL.md`: `overwrite` replaces the file without asking, `marker-merge` keeps the project section, and pinned files are skipped.
4. **Verify**: each sentence about update matches the type of every file it names.

## Why This Works
Users decide from this section whether to save their own changes before they update.

## What Fails (Reference Only)
- The v3.20.0 draft, written from memory → said update asks before it replaces a changed rule file. It does not

## Verification
- [ ] The Upgrading section names each changed framework file and says what happens to a local change in it
