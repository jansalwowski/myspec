# Cross-spec offer

When to offer `/myspec:cross-spec-validation` in a next-step menu. Used by `feature-spec`, `feature-spec-review` and `feature-update`.

## The condition

Offer it only when another spec exists to compare against: `${aiDir}/features/index.yaml`, or a feature-level `${aiDir}/features/*/index.yaml` (its `sub-features:` list), lists a feature or sub-feature other than the target, and that entry's `spec.md` exists.

- An entry with no spec.md (for example `status: planned`) does not count.
- A spec.md that no index.yaml lists does not count either: the manifest is the source.

## Building the menu

1. Check the condition before you build the menu.
2. When it fails, leave the option out and mark the option the calling skill names as `(Recommended)`.
3. Still ask the question, with at least two options. Under autopilot ([`autopilot.md`](autopilot.md)) a next-step question with a `(Recommended)` option is answered by invoking that skill; a skipped question or one with no recommended option makes autopilot stop.
