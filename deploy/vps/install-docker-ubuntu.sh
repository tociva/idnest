#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "Docker installation failed: $*" >&2
  exit 1
}

[[ ${EUID} -eq 0 ]] || fail "run this script as root"
[[ -r /etc/os-release ]] || fail "/etc/os-release is unavailable"
# shellcheck source=/dev/null
source /etc/os-release
[[ ${ID:-} == ubuntu ]] || fail "automatic Docker installation supports Ubuntu only"

if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
  systemctl enable --now docker.service containerd.service
  echo "Docker Engine and Compose are already installed."
  exit 0
fi

for command in apt-get curl dpkg install; do
  command -v "$command" >/dev/null 2>&1 || fail "missing required command: $command"
done

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

architecture=$(dpkg --print-architecture)
codename=${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}
[[ -n "$codename" ]] || fail "could not determine the Ubuntu codename"

repository_file=/etc/apt/sources.list.d/docker.sources
temporary_file=$(mktemp /etc/apt/sources.list.d/.docker.sources.XXXXXX)
cleanup() { rm -f -- "$temporary_file"; }
trap cleanup EXIT HUP INT TERM
{
  echo "Types: deb"
  echo "URIs: https://download.docker.com/linux/ubuntu"
  echo "Suites: $codename"
  echo "Components: stable"
  echo "Architectures: $architecture"
  echo "Signed-By: /etc/apt/keyrings/docker.asc"
} >"$temporary_file"
chmod 0644 "$temporary_file"
mv "$temporary_file" "$repository_file"
trap - EXIT HUP INT TERM

apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker.service containerd.service
docker version >/dev/null
docker compose version >/dev/null
echo "Docker Engine and Compose installed."
