# Next stage after a spec check

Which design stage comes next, and when to offer `/myspec:cross-spec-validation` as a next stage. Used by `feature-spec-review`, `feature-update` and `cross-spec-validation`.

## The cross-spec condition

Offer it only when another spec exists to compare against: `${aiDir}/features/index.yaml`, or a feature-level `${aiDir}/features/*/index.yaml` (its `sub-features:` list), lists a feature or sub-feature other than the target, and that entry's `spec.md` exists.

- An entry with no spec.md (for example `status: planned`) does not count.
- A spec.md that no index.yaml lists does not count either: the manifest is the source.

## Building the question

1. Check the condition before you build the question.
2. When it fails, leave the option out and mark the option the calling skill names as `(Recommended)`.
3. Under autopilot ([`autopilot.md`](autopilot.md)) the `(Recommended)` option is taken: the approval is recorded and that skill is invoked.

## The design stage

The next stage besides the cross-spec check depends on the feature's tech-spec.md:

| tech-spec.md | Next stage |
|---|---|
| Missing | `/myspec:feature-tech-spec` |
| `draft`, or its `based_on_spec_version` differs from spec.md's `spec_version` | `/myspec:feature-tech-spec-review` |
| `approved`, versions equal | `/myspec:feature-plan` |

Never name `feature-tech-spec` when the file exists: it would write the design again.
