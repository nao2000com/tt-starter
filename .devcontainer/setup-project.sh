#!/usr/bin/env bash
# Prepares a new project made from tt-starter: fetches the initial files of Tokotachi
# with tt and generates .claude/. Run it once, with a clean working tree:
#   bash .devcontainer/setup-project.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ -d prompts/manifest ]; then echo "準備は済んでいます。"; exit 0; fi
if [ -n "$(git status --porcelain)" ]; then
  echo "コミットしていない変更があります。コミットしてから実行してください。"; exit 1
fi

# Without a login, GitHub allows only 60 requests per hour for a whole office network.
if token="$(gh auth token 2>/dev/null)"; then export GITHUB_TOKEN="$token"; fi
echo "Tokotachi の初期ファイルを取得しています..."
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
{ tt scaffold --default --yes && tt scaffold project axsh-go-standard --default --yes &&
  tt prompt update --target claude; } </dev/null >"$log" 2>&1 ||
  { tr '\r' '\n' <"$log" | grep -iE 'error|fail' | head -n 5; echo "Tokotachi の初期ファイルを取得できませんでした。"; exit 1; }
[ -f .claude/skills/create-specification/SKILL.md ] && [ -f .claude/rules/project-instructions.md ] ||
  { echo "Tokotachi のファイルがそろいませんでした。"; exit 1; }

# The license covers only the files of tt-starter, not the new project.
if [ -f LICENSE ]; then git mv LICENSE .devcontainer/LICENSE; fi
echo "Tokotachi の初期ファイルを用意しました。"
