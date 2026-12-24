#!/bin/sh
# Ensemble in one window that holds the whole GEOS desktop (single mode).
# GEOS starts its default launcher and restores the last state; ensemble.sh
# starts GeoManager and gives each GEOS window a window of its own.
set -u

SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
GEOS_HOST="single"
ENSEMBLE_DESKTOP="1"
export GEOS_HOST ENSEMBLE_DESKTOP

exec "$SCRIPT_DIR/ensemble.sh" "$@"
