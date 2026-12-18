#!/usr/bin/env bash
# Billing-style app whose loan-application feature has an approved spec and a
# flow.yml (feature-spec's flow model) with five seeded holes: a branch to a
# step that is not declared (guarantor), a dead end (proof has no way on), a
# field used on a path that skips the step collecting it (employer on review),
# a field asked twice (age on eligibility and again on contact), and a review
# Change transition that does not return to the review (to income). The
# prompt runs feature-mockup in --flow mode, whose flow-check must report all
# five before any screen is built.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../_fixtures/lib.sh"
myspec_init
cp -R "$(dirname "${BASH_SOURCE[0]}")/workspace/." .
register_feature loan-application approved
git_commit_all "chore: loan-application spec and flow model"
