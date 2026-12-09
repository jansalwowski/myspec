#!/usr/bin/env bash
# The off arm of the auto_parallel_phases pair (#592): the same workspace as
# feature-implement-parallel-phases-on, with the plan's key set to false.
set -euo pipefail
AUTO_PARALLEL_PHASES=false . "$(dirname "${BASH_SOURCE[0]}")/../feature-implement-parallel-phases-on/fixture.sh"
