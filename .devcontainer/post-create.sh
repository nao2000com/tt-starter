#!/usr/bin/env bash
# Checks after container creation. Can also be run by hand:
#   bash .devcontainer/post-create.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "== バージョン =="
git --version
go version
gh --version | head -n 1
glab --version
echo "node $(node --version)"
if command -v python >/dev/null; then python --version; fi
echo "claude $(claude --version)"
tt version
# The Docker daemon starts in the background together with the container.
timeout 60 bash -c 'until docker info >/dev/null 2>&1; do sleep 1; done' ||
  { echo "[NG] コンテナ内の Docker が起動しません。/tmp/dockerd.log を確認してください。"; exit 1; }
docker --version
docker compose version

echo
if [ ! -d prompts/manifest ]; then
  echo "[OK] 道具の準備ができました。"
  echo "新しいプロジェクトとして使う場合は、bash .devcontainer/setup-project.sh を実行してください。"
  exit 0
fi
echo "== tt doctor =="
if ! tt doctor; then
  echo
  echo "[NG] tt doctor で失敗があります。"
  exit 1
fi
echo
echo "[OK] 失敗はありません"
