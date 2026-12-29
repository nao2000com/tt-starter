#!/usr/bin/env bash
# Installs the software of the common rules while the container is built. The launcher writes
# packages.txt (from Ubuntu) and devcontainer-feature.json (the other features). Do not edit them.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
mapfile -t packages <packages.txt
[ "${#packages[@]}" -gt 0 ] || exit 0
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends -- "${packages[@]}"
rm -rf /var/lib/apt/lists/*
