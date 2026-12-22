# Cross-spec offer

When to offer `/myspec:cross-spec-validation` as a next stage. Used by the approval questions of `feature-spec-review` and `feature-update`.

## The condition

Offer it only when another spec exists to compare against: `${aiDir}/features/index.yaml`, or a feature-level `${aiDir}/features/*/index.yaml` (its `sub-features:` list), lists a feature or sub-feature other than the target, and that entry's `spec.md` exists.

- An entry with no spec.md (for example `status: planned`) does not count.
- A spec.md that no index.yaml lists does not count either: the manifest is the source.

## Building the question

1. Check the condition before you build the question.
2. When it fails, leave the option out and mark the option the calling skill names as `(Recommended)`.
3. Under autopilot ([`autopilot.md`](autopilot.md)) the `(Recommended)` option is taken: the approval is recorded and that skill is invoked.
