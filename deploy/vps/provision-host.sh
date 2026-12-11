#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "Idnest VPS provisioning failed: $*" >&2
  exit 1
}

usage() {
  cat <<'EOF'
Usage: provision-host.sh --environment development|production --host USER@HOST
                         [--port PORT] [--version VERSION]
                         [--component auth|admin|all]
                         [--rendered-directory DIRECTORY]
                         [--backup-hook FILE] [--confirm-production]
                         [--skip-docker-install] [--skip-deploy] [--dry-run]

Provisions an existing Ubuntu ARM64 VPS. It does not create the cloud instance,
DNS, Cloudflare routes, or an external PostgreSQL service.
EOF
}

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(CDPATH='' cd "$SCRIPT_DIR/../.." && pwd)

environment=
host=
port=22
version=
component=all
rendered_directory=
backup_hook=
install_docker=true
deploy_release=true
dry_run=false
confirm_production=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --environment) [[ $# -ge 2 ]] || fail "--environment requires a value"; environment=$2; shift 2 ;;
    --host) [[ $# -ge 2 ]] || fail "--host requires a value"; host=$2; shift 2 ;;
    --port) [[ $# -ge 2 ]] || fail "--port requires a value"; port=$2; shift 2 ;;
    --version) [[ $# -ge 2 ]] || fail "--version requires a value"; version=$2; shift 2 ;;
    --component) [[ $# -ge 2 ]] || fail "--component requires a value"; component=$2; shift 2 ;;
    --rendered-directory) [[ $# -ge 2 ]] || fail "--rendered-directory requires a value"; rendered_directory=$2; shift 2 ;;
    --backup-hook) [[ $# -ge 2 ]] || fail "--backup-hook requires a value"; backup_hook=$2; shift 2 ;;
    --confirm-production) confirm_production=true; shift ;;
    --skip-docker-install) install_docker=false; shift ;;
    --skip-deploy) deploy_release=false; shift ;;
    --dry-run) dry_run=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done

case "$environment" in development|production) ;; *) fail "--environment is required" ;; esac
[[ "$host" =~ ^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+$ ]] || fail "--host must use USER@HOST form"
[[ "$port" =~ ^[0-9]+$ ]] && (( port >= 1 && port <= 65535 )) || fail "--port is invalid"
case "$component" in auth|admin|all) ;; *) fail "--component must be auth, admin, or all" ;; esac
if [[ "$deploy_release" == true ]]; then
  [[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] \
    || fail "--version is required unless --skip-deploy is used"
fi
if [[ "$environment" == production && "$dry_run" == false && "$confirm_production" != true ]]; then
  fail "production provisioning requires --confirm-production"
fi
if [[ -n "$backup_hook" ]]; then
  [[ -f "$backup_hook" && ! -L "$backup_hook" && -x "$backup_hook" ]] \
    || fail "backup hook must be an executable regular file: $backup_hook"
elif [[ "$environment" == production && "$deploy_release" == true && "$dry_run" == false ]]; then
  fail "production deployment requires --backup-hook FILE or --skip-deploy"
fi

rendered_directory=${rendered_directory:-$REPO_ROOT/tmp/rendered/$environment}
rendered_files=(deploy.conf idnest.conf auth.conf admin.conf idnest.env auth-app.env admin-app.env)
rendered_paths=()
for name in "${rendered_files[@]}"; do
  [[ -f "$rendered_directory/$name" && ! -L "$rendered_directory/$name" ]] \
    || fail "rendered file is missing: $rendered_directory/$name"
  rendered_paths+=("$rendered_directory/$name")
done

"$REPO_ROOT/deploy/vps/validate-rendered-environment.sh" "$rendered_directory" "$environment" >/dev/null

for command in ssh rsync; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done

ssh_options=(-p "$port" -o BatchMode=yes -o StrictHostKeyChecking=yes)
rsync_ssh="ssh -p $port -o BatchMode=yes -o StrictHostKeyChecking=yes"
stage="idnest-bootstrap-$environment"

if [[ "$dry_run" == true ]]; then
  if [[ "$deploy_release" == true ]]; then
    echo "Dry run: validate $environment files, upload restricted assets to $host:$stage, bootstrap, and deploy $version ($component)."
  else
    echo "Dry run: validate $environment files, upload restricted assets to $host:$stage, and bootstrap without deploying."
  fi
  exit 0
fi

architecture=$(ssh "${ssh_options[@]}" "$host" uname -m)
case "$architecture" in aarch64|arm64) ;; *) fail "remote host must be ARM64, found: $architecture" ;; esac

ssh "${ssh_options[@]}" "$host" "install -d -m 700 \"\$HOME/$stage\" \"\$HOME/$stage/rendered\""

cleanup_remote_secrets() {
  set +e
  cleanup_command='rm -f'
  for cleanup_name in "${rendered_files[@]}"; do
    cleanup_command+=" \"\$HOME/$stage/rendered/$cleanup_name\""
  done
  cleanup_command+=" \"\$HOME/$stage/pre-deploy-backup\""
  ssh "${ssh_options[@]}" "$host" \
    "$cleanup_command; rmdir \"\$HOME/$stage/rendered\" 2>/dev/null || true" >/dev/null 2>&1
}
trap cleanup_remote_secrets EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

(
  cd "$REPO_ROOT"
  rsync -aR -e "$rsync_ssh" \
    ./deploy/vps \
    ./deploy/images/Dockerfile.kratos \
    ./deploy/images/render-kratos-config.sh \
    ./config \
    "$host:$stage/"
)
rsync -a -e "$rsync_ssh" \
  "${rendered_paths[@]}" \
  "$host:$stage/rendered/"
ssh "${ssh_options[@]}" "$host" "chmod 600 \"\$HOME/$stage/rendered/\"*"
if [[ -n "$backup_hook" ]]; then
  rsync -a -e "$rsync_ssh" "$backup_hook" "$host:$stage/pre-deploy-backup"
  ssh "${ssh_options[@]}" "$host" "chmod 700 \"\$HOME/$stage/pre-deploy-backup\""
fi

if [[ "$install_docker" == true ]]; then
  ssh "${ssh_options[@]}" "$host" \
    "sudo \"\$HOME/$stage/deploy/vps/install-docker-ubuntu.sh\""
fi

ssh "${ssh_options[@]}" "$host" \
  "sudo \"\$HOME/$stage/deploy/vps/bootstrap-idnest-host.sh\" --environment '$environment' --config-directory \"\$HOME/$stage/rendered\" --repo-root \"\$HOME/$stage\""

if [[ -n "$backup_hook" ]]; then
  ssh "${ssh_options[@]}" "$host" \
    "sudo install -o root -g root -m 700 \"\$HOME/$stage/pre-deploy-backup\" /etc/idnest/pre-deploy-backup"
fi

if [[ "$deploy_release" == true ]]; then
  ssh "${ssh_options[@]}" "$host" "sudo deploy-idnest-version '$version' '$component'"
fi

echo "Provisioned $environment on $host."
