#!/bin/sh
# Ensemble in one window that holds the whole GEOS desktop (single mode).
# ensemble.sh gives each GEOS window a window of its own.
set -u

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
GEOS_HOST="single"
export GEOS_HOST

exec "$SCRIPT_DIR/ensemble.sh" "$@"
