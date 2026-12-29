#!/usr/bin/env bash
# The state feature-implement-fix-blockers starts from: a finished run whose
# saved final review says needs-fixes (#796).
set -euo pipefail
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../feature-implement-fix-blockers/fixture.sh"
