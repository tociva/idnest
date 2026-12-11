#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  echo "Idnest backup installation failed: $*" >&2
  exit 1
}

[[ ${EUID} -eq 0 ]] || fail "run this installer as root"
[[ $# -le 1 ]] || fail "usage: $0 [SOURCE_DIRECTORY]"

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SOURCE_DIRECTORY=${1:-$SCRIPT_DIR}
CONFIG_ROOT=/etc/idnest
BACKUP_CONFIG=$CONFIG_ROOT/backup.conf

for command in docker install; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done
for file in \
  "$SOURCE_DIRECTORY/idnest-production-backup.sh" \
  "$SOURCE_DIRECTORY/idnest-verify-backup.sh" \
  "$SOURCE_DIRECTORY/backup.conf.example"; do
  [[ -f "$file" && ! -L "$file" ]] || fail "required regular file is missing: $file"
done

install -d -o root -g root -m 700 "$CONFIG_ROOT"
install -o root -g root -m 700 \
  "$SOURCE_DIRECTORY/idnest-production-backup.sh" \
  "$CONFIG_ROOT/pre-deploy-backup"
install -o root -g root -m 755 \
  "$SOURCE_DIRECTORY/idnest-verify-backup.sh" \
  /usr/local/sbin/verify-idnest-backup

if [[ ! -e "$BACKUP_CONFIG" ]]; then
  install -o root -g root -m 600 "$SOURCE_DIRECTORY/backup.conf.example" "$BACKUP_CONFIG"
  echo "Created backup configuration: $BACKUP_CONFIG"
fi
[[ -f "$BACKUP_CONFIG" && ! -L "$BACKUP_CONFIG" ]] || fail "backup configuration is unsafe"

# shellcheck source=/dev/null
source "$BACKUP_CONFIG"
: "${BACKUP_ROOT:?BACKUP_ROOT is required in $BACKUP_CONFIG}"
: "${POSTGRES_BACKUP_IMAGE:?POSTGRES_BACKUP_IMAGE is required in $BACKUP_CONFIG}"
case "$BACKUP_ROOT" in /*) ;; *) fail "BACKUP_ROOT must be absolute" ;; esac
BACKUP_ROOT=${BACKUP_ROOT%/}
case "$BACKUP_ROOT" in
  ""|/|/bin|/boot|/dev|/etc|/home|/opt|/root|/run|/sbin|/srv|/tmp|/usr|/var)
    fail "BACKUP_ROOT is too broad: $BACKUP_ROOT"
    ;;
esac
[[ "$POSTGRES_BACKUP_IMAGE" =~ ^[A-Za-z0-9._/:@-]+$ ]] || fail "POSTGRES_BACKUP_IMAGE is invalid"

install -d -o root -g root -m 700 "$BACKUP_ROOT"
[[ ! -L "$BACKUP_ROOT" ]] || fail "BACKUP_ROOT must not be a symbolic link"
docker pull "$POSTGRES_BACKUP_IMAGE"
docker image inspect "$POSTGRES_BACKUP_IMAGE" >/dev/null

echo "Installed production backup hook: $CONFIG_ROOT/pre-deploy-backup"
echo "Review $BACKUP_CONFIG and configure POST_BACKUP_HOOK when off-host replication is required."
echo "Run one manual backup and verify it before the first production deployment."
