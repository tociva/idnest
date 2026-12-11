#!/usr/bin/env sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: validate-environment.sh development|production [ENV_FILE]" >&2
  exit 2
fi

environment=$1
case "$environment" in
  development|production) ;;
  *) echo "environment must be development or production" >&2; exit 2 ;;
esac

environment_file=${2:-$REPO_ROOT/tmp/$environment.env}
exec node "$SCRIPT_DIR/environment.mjs" validate "$environment" "$environment_file"
