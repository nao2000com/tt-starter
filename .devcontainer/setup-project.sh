#!/usr/bin/env bash
# Prepares a new project made from tt-starter: fetches the initial files of Tokotachi
# with tt and generates .claude/. Run it once, with a clean working tree:
#   bash .devcontainer/setup-project.sh
# With the argument "common-rules" it becomes a project that holds the common rules of an
# organization.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ -d prompts/manifest ]; then echo "準備は済んでいます。"; exit 0; fi
if [ -n "$(git status --porcelain)" ]; then
  echo "コミットしていない変更があります。コミットしてから実行してください。"; exit 1
fi

# Without a login, GitHub allows only 60 requests per hour for a whole office network.
if token="$(gh auth token 2>/dev/null)"; then export GITHUB_TOKEN="$token"; fi
echo "Tokotachi の初期ファイルを取得しています..."
# The launcher updates the environment later, and needs to know what it started from.
git rev-parse HEAD >.devcontainer/.tt-starter
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
{ tt scaffold --default --yes && tt scaffold project axsh-go-standard --default --yes &&
  if [ "${1:-}" = common-rules ]; then cp -r templates/common-rules/. .; fi &&
  tt prompt update --target claude; } </dev/null >"$log" 2>&1 ||
  {
    tr '\r' '\n' <"$log" | grep -iE 'error|fail' | head -n 5
    if [ -z "${GITHUB_TOKEN:-}" ] && grep -qE 'HTTP (403|429)|rate limit' "$log"; then
      echo "GitHub にログインしていないため、取得できる回数の上限に達しました（同じ回線の全員で合わせた回数です）。"
      echo "GitHub にログインするか、1 時間ほど待ってから、もう一度実行してください。"
    fi
    echo "Tokotachi の初期ファイルを取得できませんでした。"; exit 1
  }
[ -f .claude/skills/create-specification/SKILL.md ] && [ -f .claude/rules/project-instructions.md ] ||
  { echo "Tokotachi のファイルがそろいませんでした。"; exit 1; }

# Stops requests to the AI in a branch that is already merged.
[ -e .claude/settings.json ] || cp .devcontainer/claude-settings.json .claude/settings.json

# The template and the checker are only for projects that hold common rules.
if [ "${1:-}" != common-rules ]; then git rm -rq --ignore-unmatch tools/common-rules; fi
git rm -rq --ignore-unmatch templates docs
# The license covers only the files of tt-starter, not the new project.
if [ -f LICENSE ]; then git mv LICENSE .devcontainer/LICENSE; fi
echo "Tokotachi の初期ファイルを用意しました。"
