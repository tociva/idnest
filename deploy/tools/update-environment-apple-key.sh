#!/usr/bin/env sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "usage: update-environment-apple-key.sh development|production PRIVATE_KEY_FILE [ENV_FILE]" >&2
  exit 2
fi

environment=$1
private_key_file=$2
case "$environment" in
  development|production) ;;
  *) echo "environment must be development or production" >&2; exit 2 ;;
esac

environment_file=${3:-$REPO_ROOT/tmp/$environment.env}
exec "$SCRIPT_DIR/update-development-apple-key.sh" "$private_key_file" "$environment_file"
