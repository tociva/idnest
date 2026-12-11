#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  echo "Idnest backup verification failed: $*" >&2
  exit 1
}

[[ ${EUID} -eq 0 ]] || fail "run this verifier as root"
[[ $# -eq 1 ]] || fail "usage: $0 BACKUP_DIRECTORY"

backup_directory=$1
BACKUP_CONFIG=${IDNEST_BACKUP_CONFIG:-/etc/idnest/backup.conf}
[[ -d "$backup_directory" && ! -L "$backup_directory" ]] || fail "backup directory is invalid"
[[ -f "$BACKUP_CONFIG" && ! -L "$BACKUP_CONFIG" ]] || fail "backup configuration is missing"

# shellcheck source=/dev/null
source "$BACKUP_CONFIG"
: "${POSTGRES_BACKUP_IMAGE:?POSTGRES_BACKUP_IMAGE is required in $BACKUP_CONFIG}"

for command in docker sha256sum; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done
for file in hydra.dump kratos.dump authz.dump SHA256SUMS METADATA; do
  [[ -f "$backup_directory/$file" && ! -L "$backup_directory/$file" ]] \
    || fail "backup file is missing or unsafe: $file"
done

(
  cd "$backup_directory"
  sha256sum --check SHA256SUMS
)

docker image inspect "$POSTGRES_BACKUP_IMAGE" >/dev/null 2>&1 \
  || fail "backup image is not installed: $POSTGRES_BACKUP_IMAGE"
for dump_file in hydra.dump kratos.dump authz.dump; do
  docker run --rm \
    --user 0:0 \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=32m \
    --cap-drop ALL \
    --security-opt no-new-privileges:true \
    --volume "$backup_directory:/backup:ro" \
    "$POSTGRES_BACKUP_IMAGE" \
    pg_restore --list "/backup/$dump_file" >/dev/null
done

echo "Backup checksums and PostgreSQL archives are valid: $backup_directory"
