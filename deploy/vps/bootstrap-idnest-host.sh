#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "Idnest host bootstrap failed: $*" >&2
  exit 1
}

[[ ${EUID} -eq 0 ]] || fail "run this script as root (for example, sudo $0)"

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)
ENVIRONMENT=development
CONFIG_DIRECTORY=

usage() {
  cat <<'EOF'
Usage: bootstrap-idnest-host.sh [--environment development|production]
                                [--config-directory DIRECTORY]
                                [--repo-root DIRECTORY]

Installs the Idnest host assets. When --config-directory is provided it must
contain the seven files rendered by deploy/tools/render-environment.sh.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --environment)
      [[ $# -ge 2 ]] || fail "--environment requires a value"
      ENVIRONMENT=$2
      shift 2
      ;;
    --config-directory)
      [[ $# -ge 2 ]] || fail "--config-directory requires a value"
      CONFIG_DIRECTORY=$2
      shift 2
      ;;
    --repo-root)
      [[ $# -ge 2 ]] || fail "--repo-root requires a value"
      REPO_ROOT=$2
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *) fail "unknown argument: $1" ;;
  esac
done

case "$ENVIRONMENT" in
  development|production) ;;
  *) fail "environment must be development or production" ;;
esac
[[ -d "$REPO_ROOT" && ! -L "$REPO_ROOT" ]] || fail "repository root is invalid: $REPO_ROOT"
if [[ -n "$CONFIG_DIRECTORY" ]]; then
  [[ -d "$CONFIG_DIRECTORY" && ! -L "$CONFIG_DIRECTORY" ]] \
    || fail "configuration directory is invalid: $CONFIG_DIRECTORY"
fi

APP_ROOT=/opt/idnest
CONFIG_ROOT=/etc/idnest
STATE_ROOT=/var/lib/idnest

for command in chmod chown cp docker find install mkdir; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done
docker compose version >/dev/null 2>&1 || fail "Docker Compose plugin is required"

required_files=(
  "$REPO_ROOT/deploy/vps/compose.auth.yaml"
  "$REPO_ROOT/deploy/vps/compose.admin.yaml"
  "$REPO_ROOT/deploy/vps/compose.idnest.yaml"
  "$REPO_ROOT/deploy/vps/deploy-idnest-version.sh"
  "$REPO_ROOT/deploy/vps/validate-app-env.sh"
  "$REPO_ROOT/deploy/vps/validate-rendered-environment.sh"
  "$REPO_ROOT/deploy/vps/deploy.conf.example"
  "$REPO_ROOT/deploy/vps/deploy.production.conf.example"
  "$REPO_ROOT/deploy/vps/auth.conf.example"
  "$REPO_ROOT/deploy/vps/admin.conf.example"
  "$REPO_ROOT/deploy/vps/idnest.conf.example"
  "$REPO_ROOT/deploy/vps/auth.production.conf.example"
  "$REPO_ROOT/deploy/vps/admin.production.conf.example"
  "$REPO_ROOT/deploy/vps/idnest.production.conf.example"
  "$REPO_ROOT/deploy/images/Dockerfile.kratos"
  "$REPO_ROOT/deploy/images/render-kratos-config.sh"
  "$REPO_ROOT/config/kratos.tpl.yml"
  "$REPO_ROOT/config/kratos/identity.schema.json"
)
for file in "${required_files[@]}"; do
  [[ -f "$file" && ! -L "$file" ]] || fail "required regular file is missing: $file"
done

install -d -o root -g root -m 755 \
  "$APP_ROOT/auth" "$APP_ROOT/admin" "$APP_ROOT/identity/kratos-build/config/kratos" \
  "$STATE_ROOT/releases"
install -d -o root -g root -m 700 "$CONFIG_ROOT"

install -o root -g root -m 644 "$REPO_ROOT/deploy/vps/compose.auth.yaml" "$APP_ROOT/auth/compose.yaml"
install -o root -g root -m 644 "$REPO_ROOT/deploy/vps/compose.admin.yaml" "$APP_ROOT/admin/compose.yaml"
install -o root -g root -m 644 "$REPO_ROOT/deploy/vps/compose.idnest.yaml" "$APP_ROOT/identity/compose.yaml"
install -o root -g root -m 644 "$REPO_ROOT/deploy/images/Dockerfile.kratos" "$APP_ROOT/identity/kratos-build/Dockerfile"
install -o root -g root -m 755 "$REPO_ROOT/deploy/images/render-kratos-config.sh" \
  "$APP_ROOT/identity/kratos-build/render-kratos-config.sh"
install -o root -g root -m 644 "$REPO_ROOT/config/kratos.tpl.yml" \
  "$APP_ROOT/identity/kratos-build/config/kratos.tpl.yml"
find "$APP_ROOT/identity/kratos-build/config/kratos" -mindepth 1 -delete
cp -R "$REPO_ROOT/config/kratos/." "$APP_ROOT/identity/kratos-build/config/kratos/"
find "$APP_ROOT/identity/kratos-build/config/kratos" -type d -exec chmod 755 {} +
find "$APP_ROOT/identity/kratos-build/config/kratos" -type f -exec chmod 644 {} +
chown -R root:root "$APP_ROOT/identity/kratos-build/config"

install -o root -g root -m 755 "$REPO_ROOT/deploy/vps/deploy-idnest-version.sh" /usr/local/sbin/deploy-idnest-version
install -o root -g root -m 755 "$REPO_ROOT/deploy/vps/validate-app-env.sh" /usr/local/sbin/validate-idnest-app-env
install -o root -g root -m 755 "$REPO_ROOT/deploy/vps/validate-rendered-environment.sh" \
  /usr/local/sbin/validate-idnest-environment

install_default() {
  local source=$1 destination=$2
  if [[ ! -e "$destination" ]]; then
    install -o root -g root -m 600 "$source" "$destination"
    echo "Created configuration template: $destination"
  fi
}

if [[ "$ENVIRONMENT" == production ]]; then
  install_default "$REPO_ROOT/deploy/vps/deploy.production.conf.example" "$CONFIG_ROOT/deploy.conf"
  install_default "$REPO_ROOT/deploy/vps/auth.production.conf.example" "$CONFIG_ROOT/auth.conf"
  install_default "$REPO_ROOT/deploy/vps/admin.production.conf.example" "$CONFIG_ROOT/admin.conf"
  install_default "$REPO_ROOT/deploy/vps/idnest.production.conf.example" "$CONFIG_ROOT/idnest.conf"
else
  install_default "$REPO_ROOT/deploy/vps/deploy.conf.example" "$CONFIG_ROOT/deploy.conf"
  install_default "$REPO_ROOT/deploy/vps/auth.conf.example" "$CONFIG_ROOT/auth.conf"
  install_default "$REPO_ROOT/deploy/vps/admin.conf.example" "$CONFIG_ROOT/admin.conf"
  install_default "$REPO_ROOT/deploy/vps/idnest.conf.example" "$CONFIG_ROOT/idnest.conf"
fi

if [[ -n "$CONFIG_DIRECTORY" ]]; then
  rendered_files=(
    deploy.conf idnest.conf auth.conf admin.conf
    idnest.env auth-app.env admin-app.env
  )
  for name in "${rendered_files[@]}"; do
    source_file=$CONFIG_DIRECTORY/$name
    [[ -f "$source_file" && ! -L "$source_file" ]] \
      || fail "rendered configuration is missing: $source_file"
    install -o root -g root -m 600 "$source_file" "$CONFIG_ROOT/$name"
  done

  /usr/local/sbin/validate-idnest-app-env "$CONFIG_ROOT/idnest.env" identity >/dev/null
  /usr/local/sbin/validate-idnest-app-env "$CONFIG_ROOT/auth-app.env" auth >/dev/null
  /usr/local/sbin/validate-idnest-app-env "$CONFIG_ROOT/admin-app.env" admin >/dev/null
  /usr/local/sbin/validate-idnest-environment "$CONFIG_ROOT" "$ENVIRONMENT" >/dev/null
fi

config_environment() {
  local file=$1
  (
    unset IDNEST_ENVIRONMENT
    # shellcheck source=/dev/null
    source "$file"
    printf '%s' "${IDNEST_ENVIRONMENT:-}"
  )
}

for file in deploy.conf idnest.conf auth.conf admin.conf; do
  actual_environment=$(config_environment "$CONFIG_ROOT/$file")
  [[ "$actual_environment" == "$ENVIRONMENT" ]] \
    || fail "$CONFIG_ROOT/$file belongs to environment '${actual_environment:-unset}', expected '$ENVIRONMENT'"
done

# shellcheck source=/dev/null
source "$CONFIG_ROOT/idnest.conf"
: "${IDNEST_RUNTIME_NETWORK:?IDNEST_RUNTIME_NETWORK is required in $CONFIG_ROOT/idnest.conf}"
if ! docker network inspect "$IDNEST_RUNTIME_NETWORK" >/dev/null 2>&1; then
  docker network create "$IDNEST_RUNTIME_NETWORK" >/dev/null
  echo "Created Docker network: $IDNEST_RUNTIME_NETWORK"
fi

echo "Idnest host files are installed."
echo "Environment: $ENVIRONMENT"
echo "Before the first deployment:"
if [[ -z "$CONFIG_DIRECTORY" ]]; then
  echo "  1. Install the seven rendered environment files under $CONFIG_ROOT."
  echo "  2. Validate idnest.env, auth-app.env, and admin-app.env."
  echo "  3. Run: sudo deploy-idnest-version VERSION all"
else
  echo "  Run: sudo deploy-idnest-version VERSION all"
fi
