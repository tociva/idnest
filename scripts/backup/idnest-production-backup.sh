#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  echo "Idnest production backup failed: $*" >&2
  exit 1
}

[[ ${EUID} -eq 0 ]] || fail "run this hook as root"
[[ $# -eq 3 ]] || fail "usage: $0 COMPONENT VERSION production"

COMPONENT=$1
VERSION=$2
ENVIRONMENT=$3
case "$COMPONENT" in auth|admin|all) ;; *) fail "component must be auth, admin, or all" ;; esac
[[ "$VERSION" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || fail "version contains unsupported characters"
[[ "$ENVIRONMENT" == production ]] || fail "this hook only backs up production"

CONFIG_ROOT=${IDNEST_CONFIG_ROOT:-/etc/idnest}
BACKUP_CONFIG=${IDNEST_BACKUP_CONFIG:-$CONFIG_ROOT/backup.conf}
LOCK_FILE=${IDNEST_BACKUP_LOCK_FILE:-/var/lock/idnest-backup.lock}

for command in awk chmod date docker find flock install mktemp mv rm rmdir sha256sum stat; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done

for file in "$BACKUP_CONFIG" "$CONFIG_ROOT/idnest.conf" "$CONFIG_ROOT/idnest.env" "$CONFIG_ROOT/auth-app.env"; do
  [[ -f "$file" && ! -L "$file" ]] || fail "required root-owned file is missing or unsafe: $file"
  [[ $(stat -c '%U' "$file") == root ]] || fail "required file must be owned by root: $file"
  file_mode=$(stat -c '%a' "$file")
  (( (8#$file_mode & 8#022) == 0 )) || fail "required file must not be group/world writable: $file"
done

# shellcheck source=/dev/null
source "$BACKUP_CONFIG"
: "${BACKUP_ROOT:?BACKUP_ROOT is required in $BACKUP_CONFIG}"
: "${BACKUP_RETENTION_DAYS:?BACKUP_RETENTION_DAYS is required in $BACKUP_CONFIG}"
: "${POSTGRES_BACKUP_IMAGE:?POSTGRES_BACKUP_IMAGE is required in $BACKUP_CONFIG}"
: "${REQUIRE_POST_BACKUP_HOOK:=false}"
: "${POST_BACKUP_HOOK:=}"

case "$BACKUP_ROOT" in
  /*) ;;
  *) fail "BACKUP_ROOT must be an absolute path" ;;
esac
BACKUP_ROOT=${BACKUP_ROOT%/}
case "$BACKUP_ROOT" in
  ""|/|/bin|/boot|/dev|/etc|/home|/opt|/root|/run|/sbin|/srv|/tmp|/usr|/var)
    fail "BACKUP_ROOT is too broad: $BACKUP_ROOT"
    ;;
esac
[[ "$BACKUP_RETENTION_DAYS" =~ ^[0-9]+$ ]] || fail "BACKUP_RETENTION_DAYS must be a non-negative integer"
[[ "$POSTGRES_BACKUP_IMAGE" =~ ^[A-Za-z0-9._/:@-]+$ ]] || fail "POSTGRES_BACKUP_IMAGE is invalid"
case "$REQUIRE_POST_BACKUP_HOOK" in true|false) ;; *) fail "REQUIRE_POST_BACKUP_HOOK must be true or false" ;; esac
if [[ -n "$POST_BACKUP_HOOK" ]]; then
  [[ "$POST_BACKUP_HOOK" == /* ]] || fail "POST_BACKUP_HOOK must be an absolute path"
  [[ -f "$POST_BACKUP_HOOK" && ! -L "$POST_BACKUP_HOOK" && -x "$POST_BACKUP_HOOK" ]] \
    || fail "POST_BACKUP_HOOK must be an executable regular file"
elif [[ "$REQUIRE_POST_BACKUP_HOOK" == true ]]; then
  fail "REQUIRE_POST_BACKUP_HOOK=true but POST_BACKUP_HOOK is not configured"
fi

dotenv_value() {
  local file=$1 wanted=$2
  awk -v wanted="$wanted" '
    /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=/ {
      key = $0
      sub(/^[[:space:]]*/, "", key)
      sub(/[[:space:]]*=.*/, "", key)
      if (key == wanted) {
        value = $0
        sub(/^[^=]*=/, "", value)
        sub(/^[[:space:]]*/, "", value)
        sub(/[[:space:]]*$/, "", value)
        if (value ~ /^".*"$/ || value ~ /^\047.*\047$/) {
          value = substr(value, 2, length(value) - 2)
        }
        print value
        exit
      }
    }
  ' "$file"
}

runtime_network=$(dotenv_value "$CONFIG_ROOT/idnest.conf" IDNEST_RUNTIME_NETWORK)
hydra_dsn=$(dotenv_value "$CONFIG_ROOT/idnest.env" HYDRA_DSN)
kratos_dsn=$(dotenv_value "$CONFIG_ROOT/idnest.env" KRATOS_DSN)
authz_dsn=$(dotenv_value "$CONFIG_ROOT/auth-app.env" AUTHZ_DATABASE_URL)

[[ -n "$runtime_network" ]] || fail "IDNEST_RUNTIME_NETWORK is missing"
[[ "$hydra_dsn" != *$'\n'* && "$hydra_dsn" == */hydra_prod\?* ]] || fail "HYDRA_DSN must select hydra_prod"
[[ "$kratos_dsn" != *$'\n'* && "$kratos_dsn" == */kratos_prod\?* ]] || fail "KRATOS_DSN must select kratos_prod"
[[ "$authz_dsn" != *$'\n'* && "$authz_dsn" == */authz_prod\?* ]] || fail "AUTHZ_DATABASE_URL must select authz_prod"

docker image inspect "$POSTGRES_BACKUP_IMAGE" >/dev/null 2>&1 \
  || fail "backup image is not installed; run scripts/backup/install-idnest-production-backup.sh"
docker network inspect "$runtime_network" >/dev/null 2>&1 \
  || fail "Idnest runtime network does not exist: $runtime_network"

install -d -o root -g root -m 700 "$BACKUP_ROOT"
[[ ! -L "$BACKUP_ROOT" ]] || fail "BACKUP_ROOT must not be a symbolic link"

exec 9>"$LOCK_FILE"
flock -n 9 || fail "another Idnest backup is running"

timestamp=$(date -u '+%Y%m%dT%H%M%SZ')
backup_name=$timestamp-$VERSION-$COMPONENT
final_directory=$BACKUP_ROOT/$backup_name
[[ ! -e "$final_directory" ]] || fail "backup destination already exists: $final_directory"

umask 077
staging_directory=$(mktemp -d "$BACKUP_ROOT/.partial-$backup_name.XXXXXX")
backup_complete=false
cleanup() {
  if [[ "$backup_complete" != true && -n ${staging_directory:-} && -d "$staging_directory" ]]; then
    find "$staging_directory" -depth -mindepth 1 -delete
    rmdir "$staging_directory" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

backup_database() {
  local logical_name=$1 database_name=$2 database_url=$3 dump_file env_file
  dump_file=$logical_name.dump
  env_file=$staging_directory/.${logical_name}.env
  printf 'DATABASE_URL=%s\n' "$database_url" >"$env_file"
  chmod 600 "$env_file"

  echo "Backing up $database_name..."
  docker run --rm \
    --network "$runtime_network" \
    --add-host host.docker.internal:host-gateway \
    --env-file "$env_file" \
    --user 0:0 \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=64m \
    --cap-drop ALL \
    --security-opt no-new-privileges:true \
    --volume "$staging_directory:/backup" \
    "$POSTGRES_BACKUP_IMAGE" \
    sh -euc 'pg_dump --dbname="$DATABASE_URL" --format=custom --compress=9 --no-owner --no-acl --file="/backup/$1"' \
    backup "$dump_file"

  rm -f "$env_file"
  chmod 600 "$staging_directory/$dump_file"
  docker run --rm \
    --user 0:0 \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=32m \
    --cap-drop ALL \
    --security-opt no-new-privileges:true \
    --volume "$staging_directory:/backup:ro" \
    "$POSTGRES_BACKUP_IMAGE" \
    pg_restore --list "/backup/$dump_file" >/dev/null
}

backup_database hydra hydra_prod "$hydra_dsn"
backup_database kratos kratos_prod "$kratos_dsn"
backup_database authz authz_prod "$authz_dsn"

(
  cd "$staging_directory"
  sha256sum hydra.dump kratos.dump authz.dump >SHA256SUMS
  sha256sum --check SHA256SUMS >/dev/null
)
chmod 600 "$staging_directory/SHA256SUMS"

image_id=$(docker image inspect --format '{{.Id}}' "$POSTGRES_BACKUP_IMAGE")
{
  printf 'CREATED_AT=%s\n' "$timestamp"
  printf 'ENVIRONMENT=%s\n' "$ENVIRONMENT"
  printf 'COMPONENT=%s\n' "$COMPONENT"
  printf 'VERSION=%s\n' "$VERSION"
  printf 'POSTGRES_BACKUP_IMAGE=%s\n' "$POSTGRES_BACKUP_IMAGE"
  printf 'POSTGRES_BACKUP_IMAGE_ID=%s\n' "$image_id"
  printf 'DATABASES=hydra_prod,kratos_prod,authz_prod\n'
} >"$staging_directory/METADATA"
chmod 600 "$staging_directory/METADATA"

mv "$staging_directory" "$final_directory"
staging_directory=
backup_complete=true
trap - EXIT HUP INT TERM

if [[ -n "$POST_BACKUP_HOOK" ]]; then
  echo "Running configured off-host backup hook..."
  "$POST_BACKUP_HOOK" "$final_directory"
fi

if (( BACKUP_RETENTION_DAYS >= 0 )); then
  while IFS= read -r -d '' expired_directory; do
    case "$expired_directory" in
      "$BACKUP_ROOT"/20??????T??????Z-*)
        find "$expired_directory" -depth -mindepth 1 -delete
        rmdir "$expired_directory"
        ;;
      *) fail "refusing to remove unexpected retention target: $expired_directory" ;;
    esac
  done < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
    -name '20??????T??????Z-*' -mtime "+$BACKUP_RETENTION_DAYS" -print0)
fi

echo "Verified production backup created: $final_directory"
