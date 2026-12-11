#!/usr/bin/env sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)

case "${1:-}" in
  -h|--help)
    echo "usage: create-development-env.sh [DEVELOPMENT_ENV]" >&2
    echo "Compatibility wrapper for create-environment-env.sh development." >&2
    exit 0
    ;;
esac
[ "$#" -le 1 ] || { echo "usage: create-development-env.sh [DEVELOPMENT_ENV]" >&2; exit 2; }

exec "$SCRIPT_DIR/create-environment-env.sh" development "${1:-$REPO_ROOT/tmp/development.env}"
