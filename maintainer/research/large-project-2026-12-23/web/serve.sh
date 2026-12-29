#!/bin/bash
# serve.sh <tree>
# Start the project's own disposable e2e instance from a tree, until Ctrl-C or TERM.
# Page: http://localhost:4201, API: http://localhost:8001. Login: playwright / playwright.
# It uses its own Redis on port 6399, never the one of this computer. LIBMAGIC is the folder
# with libmagic.dylib and magic.mgc.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tree=$(cd "$1" && pwd)
for port in 4201 8001 6399; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null 2>&1; then echo "port $port is in use"; exit 1; fi
done
pids=()
stop() { trap - EXIT; for p in "${pids[@]}"; do pkill -TERM -P "$p" 2>/dev/null || true; kill "$p" 2>/dev/null || true; done; }
trap stop EXIT
trap 'exit 0' INT TERM
redis-server --port 6399 --bind 127.0.0.1 --save '' --appendonly no >/dev/null & pids+=($!)
export PAPERLESS_REDIS=redis://127.0.0.1:6399 PAPERLESS_CORS_ALLOWED_HOSTS=http://localhost:4201
export PAPERLESS_CACHE_BACKEND=django.core.cache.backends.locmem.LocMemCache NG_CLI_ANALYTICS=false
(cd "$tree/src-ui" && DYLD_FALLBACK_LIBRARY_PATH=$LIBMAGIC MAGIC=$LIBMAGIC/magic.mgc \
  exec "$tree/.venv/bin/python" "$here/backend.py") & pids+=($!)
(cd "$tree/src-ui" && exec node node_modules/@angular/cli/bin/ng.js serve --configuration=e2e --port 4201) & pids+=($!)
wait
