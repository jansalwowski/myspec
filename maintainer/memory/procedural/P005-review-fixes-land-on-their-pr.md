---
id: P005
type: procedural
hook: "review fixes on stacked PRs, partial stack release, backport"
polarity: negative
feature: ""
created: 2026-10-04
validated: 2026-12-04
validation_count: 1
triggers: [review fixes, stack tip, backport, release part of a stack]
not_for: [single PRs]
related: [P004]
---

# Commit a review fix on the PR that owns the defect

## Procedure (Do This)
1. Commit the fix on that PR's branch; rebase the children.
2. If you fixed it on the tip for speed, cherry-pick to the owning branch at once.
3. **Verify** before a release: every listed fix is in what main contains.

## Why This Works
A stack's lower PRs can ship without the upper ones.

## What Fails (Reference Only)
- ✗ 2026-10-04: fixes for #251/#253/#254 went on the 3.0 tip; 2.x shipped #251-#254 with a high-severity bare-repo defect → backport PR and a wasted eval run.

## Verification
- [ ] `git log origin/main --oneline | grep <fix subject>` before tagging
