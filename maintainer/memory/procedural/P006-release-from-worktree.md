---
id: P006
type: procedural
hook: "release, tag, push to main blocked by hooks, detached worktree"
polarity: positive
feature: ""
created: 2026-11-23
validated: 2026-12-31
validation_count: 5
triggers: [/release, cut a release, git pull blocked, push to main blocked]
not_for: [feature PRs]
related: [P001, P007]
---

# Run /release in a detached worktree; the maintainer pushes

## Procedure (Do This)
1. `git worktree add --detach <wt> origin/main`.
2. In `<wt>`: release-check, `--record`, quality + bump commits, tag locally.
3. The maintainer runs `git -C <wt> push --atomic origin HEAD:main vX.Y.Z`. Start a background job first that waits for the release and adds the notes, because the push can come hours later.
4. `gh release edit vX.Y.Z -R <owner>/<repo>` for notes; then `git pull --ff-only` in the shared checkout.
5. **Verify**: `gh release view vX.Y.Z -R <owner>/<repo>` shows the notes.

## Why This Works
The guard hooks block `git pull` in the main checkout and any push to main (P001). Since 2026-12-29 the `/release` skill runs these steps itself.

## What Fails (Reference Only)
- ✗ `release-check.sh | tail` → hides its exit code.
- ✗ Running /release in the main checkout (v3.16.1, 2026-12-21) → `git rebase`, `git pull --rebase` and `git push` were each blocked; the maintainer had to run 2 commands by hand.
- ✗ A watch for the release that ends after 2 hours (v3.22.0) → the push came later, and the notes had to wait for the maintainer to say so.
- ✗ Skipping the eval check of a release (v3.17.0) → no stored baseline, so the next check runs the whole suite twice.

## Verification
- [ ] `git rev-parse origin/main 'vX.Y.Z^{commit}'` prints one id twice. Eval cost: `quality/baselines/`, not this file
