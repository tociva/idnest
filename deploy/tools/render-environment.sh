#!/usr/bin/env sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)

if [ "$#" -lt 1 ] || [ "$#" -gt 3 ]; then
  echo "usage: render-environment.sh development|production [ENV_FILE [OUTPUT_DIRECTORY]]" >&2
  exit 2
fi

environment=$1
case "$environment" in
  development|production) ;;
  *) echo "environment must be development or production" >&2; exit 2 ;;
esac

environment_file=${2:-$REPO_ROOT/tmp/$environment.env}
output_directory=${3:-$REPO_ROOT/tmp/rendered/$environment}

node "$SCRIPT_DIR/environment.mjs" render "$environment" "$environment_file" "$output_directory"

"$REPO_ROOT/deploy/vps/validate-rendered-environment.sh" "$output_directory" "$environment" >/dev/null

echo "Validated all rendered $environment runtime files."
