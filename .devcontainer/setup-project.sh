#!/usr/bin/env bash
# Prepares a new project made from tt-starter: fetches the initial files of Tokotachi
# with tt and generates .claude/. Run it once, with a clean working tree:
#   bash .devcontainer/setup-project.sh
# With the argument "common-rules" it becomes a project that holds the common rules of an
# organization.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Only tt-starter itself has the template of the common rules. Everything below may remove
# files, so it must never run in a project that is already set up.
if [ ! -d templates/common-rules ] && [ -d prompts/manifest ]; then
  echo "準備は済んでいます。"; exit 0
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "コミットしていない変更があります。コミットしてから実行してください。"; exit 1
fi

# Without a login, GitHub allows only 60 requests per hour for a whole office network.
if token="$(gh auth token 2>/dev/null)"; then export GITHUB_TOKEN="$token"; fi
echo "Tokotachi の初期ファイルを取得しています..."
# The launcher updates the environment later, and needs to know what it started from.
version="$(git rev-parse HEAD)"
# tt-starter is developed with Tokotachi too. Its notes, backlog and specifications must not get
# into a new project, so only the files listed here stay. Anything added later is left out.
git rm -rq -- . ':!.devcontainer' ':!.gitattributes' ':!.github/copilot-instructions.md' \
  ':!.gitignore' ':!LICENSE' ':!README.md' ':!templates/common-rules' ':!tools'
# Committed, because tt puts uncommitted changes aside and would bring the files back.
git -c user.name=tt-starter -c user.email=tt-starter@localhost commit -q -m "Start from tt-starter"
echo "$version" >.devcontainer/.tt-starter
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

# These belong to tt-starter itself. Finding one means that the cleanup above did not work.
for path in CONTRIBUTING.md LICENSE-tokotachi docs/backlog.md .claude/rules/tt-starter.md \
  prompts/memory/knowledge/design shared/kdb/backlog/corpus/items; do
  [ ! -e "$path" ] || { echo "tt-starter 自身の記録が混ざったため、中止しました: $path"; exit 1; }
done

# Stops requests to the AI in a branch that is already merged.
[ -e .claude/settings.json ] || cp .devcontainer/claude-settings.json .claude/settings.json

# The template and the checker are only for projects that hold common rules.
if [ "${1:-}" != common-rules ]; then git rm -rq --ignore-unmatch tools/common-rules; fi
git rm -rq --ignore-unmatch templates
# The license covers only the files of tt-starter, not the new project.
if [ -f LICENSE ]; then git mv LICENSE .devcontainer/LICENSE; fi
# Some files of Tokotachi have CRLF. Git stores LF, but scripts in this folder would not start.
git -c core.safecrlf=false add -A
{ git ls-files --eol | grep -P '^i/lf\s+w/(crlf|mixed)\s' || true; } | cut -f2 | tr '\n' '\0' | xargs -0r rm -f
git checkout-index -aq
echo "Tokotachi の初期ファイルを用意しました。"
