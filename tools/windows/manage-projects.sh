#!/usr/bin/env bash
# Backend of the Windows launcher. Runs in WSL and manages projects under ~/src.
# Exit codes: 10 = GitHub login required, 11 = certificate of GitLab not trusted,
# 12 = GitLab login required, 13 = login to an AI required.
set -euo pipefail
src="${TT_SRC_DIR:-$HOME/src}"
template="${TT_TEMPLATE:-nao2000com/tt-starter}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The single-file launcher places the Dockerfile next to this script.
dockerfile="$here/Dockerfile"
[ -f "$dockerfile" ] || dockerfile="$here/../../.devcontainer/Dockerfile"
# Written by the launcher when Windows trusts more than the public certificates.
certificates="$here/windows-ca.crt"
[ -s "$certificates" ] || certificates=
image="tt-starter-tools:$(cat "$dockerfile" ${certificates:+"$certificates"} | sha256sum | cut -c1-12)"
# The single-file launcher also places the checker of the common rules here.
checker="$here"
[ -f "$checker/rules.js" ] || checker="$(cd "$here/../common-rules" && pwd)"
config="${XDG_CONFIG_HOME:-$HOME/.config}/tt-starter"
command="${1:-}"; project="${2:-}"; branch="${3:-}"
dir="$src/$project"

# The GitLab of this PC: the URL, and "insecure" on the second line when the user
# decided to ignore certificate errors.
gitlab_file="$config/gitlab"
gitlab=; gitlab_mode=
if [ -f "$gitlab_file" ]; then { read -r gitlab; read -r gitlab_mode; } <"$gitlab_file" || true; fi

fail() { echo "$1"; exit 1; }

# GitLab groups can be nested.
repository_path='^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*$'

check_names() {
  local segment='[a-z0-9][a-z0-9._-]*'
  [[ "$project" =~ ^$segment$ ]] || fail "使えないプロジェクト名です: $project"
  [ "$#" = 0 ] || [[ "$branch" =~ ^$segment(/$segment)*$ ]] || fail "使えないブランチ名です: $branch"
  case "$branch" in main|master) fail "main / master は作業用のブランチ名に使えません。";; esac
}

check_project() {
  [ ! -L "$dir" ] && [ -d "$dir/.git" ] && [ -f "$dir/.devcontainer/devcontainer.json" ] ||
    fail "$dir は、このランチャーで扱えるプロジェクトではありません。"
}

# Turns the output of docker build (BuildKit or the older builder) into "準備中: 3 / 15".
build_progress() {
  local line step last=
  while IFS= read -r line; do
    if [[ "$line" =~ ^#[0-9]+\ \[[^]]*\ ?([0-9]+)/([0-9]+)\] ]] || [[ "$line" =~ ^Step\ ([0-9]+)/([0-9]+) ]]; then
      step="${BASH_REMATCH[1]} / ${BASH_REMATCH[2]}"
      if [ "$step" != "$last" ]; then echo "準備中: $step"; last="$step"; fi
    fi
  done
}

prepare_image() {
  [ "$(id -u)" = 1000 ] || fail "WSL のユーザー ID が 1000 ではないため、対応していません。"
  docker info >/dev/null 2>&1 || fail "Docker を使えません。「セットアップ確認」を開いてください。"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "道具のイメージを準備しています（初回は数分から数十分かかります）..."
    local context log
    context="$(mktemp -d)"; log="$context.log"
    cp "$dockerfile" "$context/Dockerfile"
    if [ -n "$certificates" ]; then cp "$certificates" "$context/"; fi
    if ! timeout 3600 docker build -t "$image" "$context" 2>&1 | tee "$log" | build_progress; then
      tail -n 5 "$log"
      if grep -qiE 'x509|certificate' "$log"; then
        echo "証明書のエラーです。「セットアップ確認」で「会社の証明書」を確かめてください。すでに OK なら、PC を再起動してください。"
      fi
      rm -rf "$context" "$log"; fail "道具のイメージを作れませんでした。"
    fi
    rm -rf "$context" "$log"
  fi
}

# Gives the Dev Container the same certificates. Projects made before this was
# supported have a Dockerfile that does not use the file.
place_certificates() {
  local target="$dir/.devcontainer/windows-ca.crt"
  grep -q 'windows-ca' "$dir/.devcontainer/Dockerfile" 2>/dev/null || return 0
  if [ -n "$certificates" ]; then cp "$certificates" "$target"; else rm -f "$target"; fi
}

tools() {
  docker run --rm -u vscode -v tt-starter-gh:/home/vscode/.config/gh \
    -v tt-starter-glab:/home/vscode/.config/glab-cli -e "TT_GITLAB=$gitlab" "$@"
}
# Worktrees record absolute paths, so use the same path as in the Dev Container.
in_project() { tools -v "$dir:/workspaces/$project" -w "/workspaces/$project" "$image" "$@"; }

# --hostname of "glab api" rejects a port, GITLAB_HOST does not.
gitlab_api() { tools "$image" timeout 60 env GITLAB_HOST="${gitlab#*://}" glab api "$@"; }

# The projects where the AI may work with fewer questions. Kept outside of the projects: it is
# the choice of one person, and it is written to the container again on every opening.
auto_file="$config/auto-approve"
auto_approve() { grep -qxF -- "$1" "$auto_file" 2>/dev/null && echo on || echo off; }
set_auto_approve() {
  local others; others="$(grep -vxF -- "$project" "$auto_file" 2>/dev/null || true)"
  mkdir -p "$config"
  { if [ -n "$others" ]; then printf '%s\n' "$others"; fi
    if [ "$1" = on ]; then echo "$project"; fi; } >"$auto_file.new"
  mv "$auto_file.new" "$auto_file"
}
# Runs in the container. Changes the settings that VS Code uses only in this container.
# "on" lets another AI review the actions (Copilot: assisted, Claude Code: auto) instead of
# skipping all checks. Claude Code has no value for auto: it starts with it when nothing is set.
write_approval() {
  local file=~/.vscode-server/data/Machine/settings.json new
  [ -e "$file" ] || echo '{}' >"$file"
  new="$(jq --arg mode "$1" '
    ."chat.tools.global.autoApprove" = false
    | ."chat.defaultConfiguration" = {mode: "interactive", approvals: (if $mode == "on" then "assisted" else "manual" end)}
    | if $mode == "on" then del(."claudeCode.initialPermissionMode") else ."claudeCode.initialPermissionMode" = "manual" end
  ' "$file")" && [ -n "$new" ] || return 1
  [ "$new" = "$(cat "$file")" ] || printf '%s\n' "$new" >"$file"
}

# Prints the certificates of a file, one per line, to compare them.
certificate_lines() { awk '/BEGIN CERT/{s="";next} /END CERT/{print s;next} {gsub(/\r/,"");s=s $0}' "$1"; }

# Tries the sites that the setup needs, from Ubuntu itself.
# network=ok, or the sites that do not answer. certs=ok, missing (Windows has some that
# Ubuntu does not have) or unavailable (a certificate is needed that Windows does not have either).
probe_network() {
  command -v curl >/dev/null || return 0
  local sites=(download.docker.com/ registry-1.docker.io/v2/ mcr.microsoft.com/v2/ ghcr.io/v2/ github.com/)
  local results blocked=() certs=ok site code bundle=/etc/ssl/certs/ca-certificates.crt
  results="$(for site in "${sites[@]}"; do
    { code=0; curl -s -o /dev/null --max-time 10 "https://$site" || code=$?; echo "$code ${site%%/*}"; } &
  done; wait)"
  while read -r code site; do
    case "$code" in 0) ;; 60|77) certs=missing;; *) blocked+=("$site");; esac
  done <<<"$results"
  if [ "${#blocked[@]}" = 0 ]; then echo "network=ok"; else echo "network=${blocked[*]}"; fi
  if [ "${#blocked[@]}" = "${#sites[@]}" ]; then return 0; fi
  if [ "$certs" = missing ] && { [ -z "$certificates" ] || { [ -f "$bundle" ] &&
    ! grep -qvxFf <(certificate_lines "$bundle") <(certificate_lines "$certificates"); }; }; then certs=unavailable; fi
  echo "certs=$certs"
}

# Returns 0 when GitLab answers, 11 when its certificate is not trusted, 1 otherwise.
probe_gitlab() {
  local code=0 options=(-sS -o /dev/null --max-time 15)
  if [ "$gitlab_mode" = insecure ]; then options+=(-k); fi
  tools "$image" curl "${options[@]}" "$gitlab/api/v4/version" 2>/dev/null || code=$?
  case "$code" in 0) return 0;; 60) return 11;; *) return 1;; esac
}

# The service of the current project. Everything that is not the GitLab of this PC
# and not on github.com cannot be used.
project_service() {
  local url; url="$(git -C "$dir" remote get-url origin 2>/dev/null || true)"
  if [ -n "$gitlab" ] && [[ "$url" == "$gitlab"/* ]]; then echo gitlab
  elif [[ "$url" =~ ^(https://|git@|ssh://git@)github\.com[:/] ]]; then echo github
  else echo other; fi
}

# Sets the owner, the name of the user.
require_login() {
  local code=0
  case "$1" in
    github)
      tools "$image" gh auth status >/dev/null 2>&1 || { echo "GitHub へのログインが必要です。"; exit 10; }
      owner="$(tools "$image" gh api user --jq .login)";;
    gitlab)
      [ -n "$gitlab" ] || { echo "GitLab へのログインが必要です。"; exit 12; }
      if owner="$(gitlab_api user 2>/dev/null | jq_tool -er .username)"; then return 0; fi
      probe_gitlab || code=$?
      case "$code" in
        0) echo "GitLab へのログインが必要です。"; exit 12;;
        11) echo "GitLab の証明書を確認できません: $gitlab"; exit 12;;
        *) fail "GitLab に接続できません: $gitlab（ネットワークや VPN を確認してください）";;
      esac;;
    *) fail "このプロジェクトの保存先は、この PC に設定した GitHub や GitLab ではありません。";;
  esac
}
# WSL may not have jq.
jq_tool() { docker run --rm -i "$image" jq "$@"; }

# Prints every repository that the user can access, including invited and organization
# ones: owner/name, "project" when it can be opened with this launcher, and "rules" when it
# holds common rules.
github_repositories() {
  tools "$image" gh api graphql --paginate -f query='
    query($endCursor: String) { viewer { repositories(first: 100, after: $endCursor,
      affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER],
      ownerAffiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER],
      orderBy: {field: PUSHED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes { nameWithOwner isTemplate isArchived
          object(expression: "HEAD:.devcontainer/devcontainer.json") { id }
          rules: object(expression: "HEAD:rules/tt-rules.json") { id } } } } }' \
    --jq '.data.viewer.repositories.nodes[]
      | [.nameWithOwner, if .object != null and (.isTemplate or .isArchived | not) then "project" else "other" end,
         if .rules != null and (.isArchived | not) then "rules" else "-" end] | @tsv'
}

# The same for GitLab. Paths can have more than two parts because groups can be nested.
gitlab_repositories() {
  gitlab_api graphql --paginate -f query='
    query($endCursor: String) { projects(membership: true, first: 50, after: $endCursor, sort: "latest_activity_desc") {
        pageInfo { hasNextPage endCursor }
        nodes { fullPath archived
          repository { blobs(paths: [".devcontainer/devcontainer.json", "rules/tt-rules.json"]) { nodes { path } } } } } }' |
    jq_tool -r '.data.projects.nodes[] | [.repository.blobs.nodes[]?.path] as $paths
      | [.fullPath, if ($paths | any(startswith(".devcontainer/"))) and (.archived | not) then "project" else "other" end,
         if ($paths | any(startswith("rules/"))) and (.archived | not) then "rules" else "-" end] | @tsv'
}

# Prints the organizations or groups in which the user may create repositories.
github_owners() {
  tools "$image" gh api graphql --paginate -f query='
    query($endCursor: String) { viewer { organizations(first: 100, after: $endCursor) {
        pageInfo { hasNextPage endCursor } nodes { login viewerCanCreateRepositories } } } }' \
    --jq '.data.viewer.organizations.nodes[] | select(.viewerCanCreateRepositories) | .login'
}
gitlab_owners() {
  local creatable maintained
  creatable="$(gitlab_api graphql --paginate -f query='
    query($endCursor: String) { currentUser { groups(first: 100, after: $endCursor, permissionScope: CREATE_PROJECTS) {
        pageInfo { hasNextPage endCursor } nodes { fullPath } } } }' |
    jq_tool -r '.data.currentUser.groups.nodes[].fullPath')" || return 1
  # By default GitLab lets developers create a project but rejects their first push to main,
  # which would leave an empty repository behind. So offer only groups with the maintainer role (40).
  maintained="$(gitlab_api --paginate 'groups?min_access_level=40&per_page=100' | jq_tool -r '.[].full_path')" || return 1
  comm -12 <(sort -u <<<"$creatable") <(sort -u <<<"$maintained")
}

pull_main() {
  in_project bash -euc '
    [ "$(git branch --show-current)" = main ] || { echo "一番上のフォルダが main ではありません。git switch main で戻してください。"; exit 1; }
    git pull --ff-only || { echo "main を取り込めませんでした。コンテナは変更していません。"; echo "main に、未コミットの変更や push していないコミットがないか確認してください。"; exit 1; }'
}

# Removes the containers of the project and prints the volumes they used.
# "set -e" does not apply inside a command substitution, so failures return explicitly.
remove_containers() {
  local ids id mounts
  ids="$(docker ps -aq)" || return 1
  for id in $ids; do
    mounts="$(docker inspect -f '{{range .Mounts}}{{println .Source}}{{end}}' "$id")" || return 1
    grep -Fxq "$dir" <<<"$mounts" || continue
    docker inspect -f '{{range .Mounts}}{{if eq .Type "volume"}}{{println .Name}}{{end}}{{end}}' "$id" || return 1
    # Stop first so that databases inside the container can shut down cleanly.
    docker stop -t 20 "$id" >/dev/null && docker rm "$id" >/dev/null || return 1
  done
}

# Runs inside the tools container. Prints the merged requests of a branch into main:
# the head commit and the ref to fetch it from.
merged_requests() {
  local url path
  url="$(git remote get-url origin)" || return 1
  if [ -n "$TT_GITLAB" ] && [[ "$url" == "$TT_GITLAB"/* ]]; then
    path="${url#"$TT_GITLAB"/}"; path="${path%.git}"
    timeout 10 env GITLAB_HOST="${TT_GITLAB#*://}" glab api \
      "projects/${path//\//%2F}/merge_requests?state=merged&target_branch=main&per_page=100&source_branch=${1//\//%2F}" |
      jq -r '.[] | select(.source_project_id == .target_project_id)
        | "\(.sha) refs/merge-requests/\(.iid)/head \(.merge_commit_sha // .squash_commit_sha // .sha)"'
  else
    gh pr list --head "$1" --base main --state merged --json number,headRefOid,mergeCommit,isCrossRepository \
      --jq '.[] | select(.isCrossRepository | not) | "\(.headRefOid) refs/pull/\(.number)/head \(.mergeCommit.oid // .headRefOid)"'
  fi
}

# Runs inside the tools container. Tells how the workflows that a merge started in main went.
# Prints ok, running or failed, the name and the address, or nothing when there are none. A later
# run in main counts instead, because it contains the same change. Argument: the commit in main.
main_pipeline() {
  local url path
  url="$(git remote get-url origin)" || return 1
  if [ -n "$TT_GITLAB" ] && [[ "$url" == "$TT_GITLAB"/* ]]; then
    path="${url#"$TT_GITLAB"/}"; path="${path%.git}"
    timeout 10 env GITLAB_HOST="${TT_GITLAB#*://}" glab api "projects/${path//\//%2F}/pipelines?ref=main&per_page=100" |
      jq -r --arg sha "$1" 'map(select(.source == "push")) | if any(.sha == $sha) then .[0] else empty end
        | [if IN(.status; "success", "skipped") then "ok" elif IN(.status; "failed", "canceled") then "failed" else "running" end, "CI/CD", .web_url] | @tsv'
  else
    timeout 10 gh run list --branch main --event push --limit 100 --json headSha,status,conclusion,workflowName,url |
      jq -r --arg sha "$1" '. as $runs | [$runs[] | select(.headSha == $sha) | .workflowName] | unique
        | map(. as $name | first($runs[] | select(.workflowName == $name)))
        | map([if .status != "completed" then "running" elif IN(.conclusion; "success", "skipped", "neutral") then "ok" else "failed" end, .workflowName, .url])
        | (map(select(.[0] == "failed")) + map(select(.[0] == "running")) + .)[0] // empty | @tsv'
  fi
}

# Runs inside the tools container. Prints how many things the AI recorded in a work folder
# but did not yet put into files for git: knowledge notes and matters to decide later.
count_notes() {
  local notes=0 matters=0
  if [ -d "$1/prompts/memory/var/intake/pending" ]; then
    notes="$(find "$1/prompts/memory/var/intake/pending" -name '*.json' | wc -l)"
  fi
  # Asks tt only when the store exists, because asking creates it.
  if [ -n "$(find "$1/shared/kdb/backlog/data" -name backlog.sqlite -print -quit 2>/dev/null)" ]; then
    # Reports one when it cannot be read, so that it is not deleted unnoticed.
    matters="$(set -o pipefail; cd "$1" && timeout 10 tt kdb backlog status 2>/dev/null </dev/null |
      jq -e '.data | .added + .changed + .deleted')" || matters=1
  fi
  printf 'notes=%s\nmatters=%s\n' "$notes" "$matters"
}

# Runs inside the tools container. Keeps what count_notes finds in a work folder inside .git of
# the project, until restore_notes puts it into the next branch. Only the AI can sort it, and in
# a merged branch it does not work any more. Fails unless everything was kept.
keep_notes() {
  local tree="$1" kept=yes store branch data file part copy corpus=shared/kdb/backlog/corpus
  store="$(git -C "$tree" rev-parse --path-format=absolute --git-common-dir)/tt-starter-notes" || return 1
  if [ "$(count_notes "$tree" | sed -n 's/^matters=//p')" != 0 ]; then
    # tt writes the matters into files for git. They are kept as a patch, and the files are put
    # back in any case, so that the folder looks as before when it is not deleted after all. tt
    # works on a copy of its store, because it would remember the matters as written.
    branch="$(git -C "$tree" symbolic-ref --short HEAD)" || return 1
    data="$(tr -c 'A-Za-z0-9._-' - <<<"$branch" | cut -c1-64)"
    data="$tree/shared/kdb/backlog/data/${data%-}-$(printf '%s' "$branch" | sha256sum | cut -c1-8)"
    [ -f "$data/backlog.sqlite" ] && copy="$(mktemp -d)" && cp -r "$data/." "$copy" || return 1
    mkdir -p "$store" && file="$(mktemp "$store/backlog-XXXXXX")" || return 1
    (cd "$tree" && BL_DB_PATH="$copy/backlog.sqlite" tt kdb backlog pack >/dev/null 2>&1 </dev/null) &&
      git -C "$tree" add -A "$corpus" &&
      git -C "$tree" diff --cached --binary -- "$corpus" >"$file" && [ -s "$file" ] || kept=no
    git -C "$tree" restore --source=HEAD --staged --worktree -- "$corpus" && git -C "$tree" clean -fdq -- "$corpus" || kept=no
    rm -rf "$copy"; [ "$kept" = yes ] || { rm -f "$file"; return 1; }
  fi
  part="$tree/prompts/memory/var/intake/pending"
  [ -d "$part" ] || return 0
  while read -r file; do
    mkdir -p "$store/pending/$(dirname "$file")" && cp "$part/$file" "$store/pending/$file" &&
      cmp -s "$part/$file" "$store/pending/$file" || return 1
  done < <(cd "$part" && find . -name '*.json')
}

# Runs inside the tools container. Puts what keep_notes kept into a new work folder and prints
# how much it was. What cannot be put there stays for the next branch.
restore_notes() {
  local tree="$1" store file notes=0 matters=0 left=0
  store="$(git -C "$tree" rev-parse --path-format=absolute --git-common-dir)/tt-starter-notes" || return 1
  [ -d "$store" ] || return 0
  if [ -d "$store/pending" ] && [ -d "$tree/prompts/memory" ]; then
    while read -r file; do
      mkdir -p "$tree/prompts/memory/var/intake/pending/$(dirname "$file")" &&
        cp "$store/pending/$file" "$tree/prompts/memory/var/intake/pending/$file" &&
        cmp -s "$store/pending/$file" "$tree/prompts/memory/var/intake/pending/$file" || { left=1; continue; }
      rm "$store/pending/$file"; notes=$((notes + 1))
    done < <(cd "$store/pending" && find . -name '*.json')
  fi
  for file in "$store"/backlog-*; do
    [ -f "$file" ] || continue
    if git -C "$tree" apply --whitespace=nowarn "$file" 2>/dev/null; then rm "$file"; matters=1; else left=1; fi
  done
  find "$store" -type d -empty -delete
  if [ "$notes" != 0 ]; then echo "前のブランチの、整理前の知識メモを引き継ぎました: $notes 件"; fi
  if [ "$matters" != 0 ]; then echo "前のブランチの「後で決めること」を引き継ぎました。"; fi
  if [ "$left" != 0 ]; then echo "引き継げなかったメモがあります。消さずに残しています: .git/tt-starter-notes"; fi
}

# Runs inside the tools container. Counts the commits that exist only on this PC. Arguments: commits
# and branches. Branches that were deleted on GitHub or GitLab do not count as pushed, but what
# was merged from them does, also after a squash.
count_unpushed() {
  local branch oid ref _ merged=() fetched=yes count
  timeout 60 git fetch -q --prune origin </dev/null 2>/dev/null || fetched=no
  while read -r branch; do
    if [ "$branch" = main ] || [ "$(git rev-list --count "refs/heads/$branch" --not --remotes)" = 0 ]; then continue; fi
    while read -r oid ref _; do
      [ -n "$oid" ] || continue
      git cat-file -e "$oid" 2>/dev/null || timeout 30 git fetch -q origin "$ref" </dev/null 2>/dev/null || continue
      merged+=("$oid")
    done < <(merged_requests "$branch" </dev/null 2>/dev/null)
  done < <(git for-each-ref --format="%(refname:lstrip=2)" refs/heads)
  count="$(git rev-list --count "$@" --not --remotes "${merged[@]}")" || return 1
  printf 'unpushed=%s\nfetched=%s\n' "$count" "$fetched"
}

# Runs inside the tools container. Prints the branches that can be deleted without
# losing work: the pull request into main is merged, it contains the local HEAD,
# and nothing is uncommitted. Anything uncertain is left out. Branches with things that
# count_notes finds are printed as "kept". The result of main_pipeline comes last.
find_merged() {
  local only="${1:-}" root tree branch head changes requests oid ref landed ignored kind pipeline
  for root in /workspaces/*/; do
    root="${root%/}"; cd "$root" || continue
    while read -r tree; do
      branch="${tree#"$root/work/"}"
      [ "$branch" != "$tree" ] && [ -e "$tree/.git" ] || continue
      [ -z "$only" ] || [ "$branch" = "$only" ] || continue
      [ "$(git -C "$tree" rev-parse --show-toplevel)" = "$tree" ] || continue
      [ "$(git -C "$tree" symbolic-ref --short -q HEAD)" = "$branch" ] || continue
      changes="$(git -C "$tree" status --porcelain)" && [ -z "$changes" ] || continue
      head="$(git -C "$tree" rev-parse HEAD)" || continue
      requests="$(set -o pipefail; merged_requests "$branch" </dev/null)" || continue
      while read -r oid ref landed; do
        [ -n "$oid" ] || continue
        if [ "$head" != "$oid" ]; then
          # Others may have pushed to the pull request after this PC did.
          git cat-file -e "$oid" 2>/dev/null || git fetch -q origin "$ref" </dev/null || continue
          git merge-base --is-ancestor "$head" "$oid" || continue
        fi
        ignored="$(git -C "$tree" -c core.quotePath=false status --porcelain --ignored | sed -n 's/^!! //p' | paste -sd '|')"
        kind=merged; [ "$(count_notes "$tree")" = $'notes=0\nmatters=0' ] || kind=kept
        pipeline="$(main_pipeline "$landed" </dev/null)" || pipeline=
        printf '%s\t%s\t%s\t%s\t%s\n' "$kind" "${root##*/}" "$branch" "$ignored" "$pipeline"
        break
      done <<<"$requests"
    done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
  done
}

# Prints the repositories with common rules, and the one that was chosen last.
print_rules_repositories() {
  local found name kind last=
  found="$("${1}_repositories")" || fail "共通ルールのリポジトリを調べられませんでした。"
  if [ -f "$config/rules-$1" ]; then read -r last <"$config/rules-$1" || true; fi
  while IFS=$'\t' read -r name _ kind; do
    [ "$kind" = rules ] && [[ "$name" =~ $repository_path ]] || continue
    echo "rules=$name"
    if [ "$name" = "$last" ]; then echo "lastrules=$name"; fi
  done <<<"$found"
}

# Sets where the common rules come from. The commit is needed only to use rules that were checked.
set_rules_source() {
  rules_repository="$2"; rules_commit="$3"
  [[ "$rules_repository" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)+$ ]] || fail "使えないリポジトリ名です: $rules_repository"
  [[ "$rules_commit" =~ ^([0-9a-f]{40,64})?$ ]] || fail "使えない版です: $rules_commit"
  if [ "$1" = gitlab ]; then rules_url="$gitlab/$rules_repository"; else rules_url="https://github.com/$rules_repository"; fi
  rules_cache="${XDG_CACHE_HOME:-$HOME/.cache}/tt-starter/common-rules/$(printf '%s' "$rules_url" | sha256sum | cut -c1-16)"
  mkdir -p "$rules_cache"
}

# Runs a command with the checker, the AI login and the cache of the rules.
with_checker() {
  tools -v tt-starter-claude:/home/vscode/.claude -e CLAUDE_CONFIG_DIR=/home/vscode/.claude -e "TT_RULES_AI=${TT_RULES_AI:-}" \
    -v "$checker:/checker:ro" ${rules_cache:+-v "$rules_cache:/cache"} "$@"
}

# Fetches the latest rules without checking anything out, and sets rules_commit.
fetch_rules() {
  rules_commit="$(with_checker "$image" bash -euc '
    [ -d /cache/repo.git ] || git init -q --bare /cache/repo.git
    timeout 60 git -C /cache/repo.git fetch -q --depth 1 --no-tags "$1.git" HEAD >&2
    git -C /cache/repo.git rev-parse FETCH_HEAD' _ "$rules_url")" || return 1
  [[ "$rules_commit" =~ ^[0-9a-f]{40,64}$ ]]
}

# Puts the checked rules into a folder of the project, given relative to it.
import_rules() {
  with_checker -v "$dir:/workspaces/$project" -w "/workspaces/$project/$1" "$image" bash -euc '
    node /checker/rules.js import /cache "$1" "$2" .
    log="$(mktemp)"
    tt prompt update --target claude </dev/null >"$log" 2>&1 || { grep -iE "error" "$log" | head -n 5; exit 1; }
    [ -f .claude/rules/common-rules.md ] || { echo "AI 用のルールを作れませんでした。"; exit 1; }' _ "$rules_commit" "$rules_url"
}

# Creates one issue for each version of the rules that did not pass, or prints the text
# when that is not possible.
report_rules() {
  local text title url=
  text="$(with_checker "$image" node /checker/rules.js issue /cache "$rules_commit")" || return 0
  title="$(jq_tool -r .title <<<"$text")"
  if [ "$1" = gitlab ]; then
    local issues="projects/${rules_repository//\//%2F}/issues"
    url="$(gitlab_api "$issues?in=title&per_page=100&search=${rules_commit:0:12}" 2>/dev/null |
      jq_tool -r --arg title "$title" 'map(select(.title == $title)) | .[0].web_url // empty')" || url=
    if [ -n "$url" ]; then echo "issue=$url"; return 0; fi
    url="$(jq_tool -c '{title, description: .body}' <<<"$text" | tools -i "$image" timeout 60 env GITLAB_HOST="${gitlab#*://}" glab api \
      --method POST -H 'Content-Type: application/json' --input - "$issues" 2>/dev/null | jq_tool -er .web_url)" || url=
  else
    url="$(tools "$image" gh api "repos/$rules_repository/issues?state=all&per_page=100" 2>/dev/null |
      jq_tool -r --arg title "$title" 'map(select(.title == $title)) | .[0].html_url // empty')" || url=
    if [ -n "$url" ]; then echo "issue=$url"; return 0; fi
    url="$(tools -i "$image" timeout 60 gh api --method POST "repos/$rules_repository/issues" --input - <<<"$text" 2>/dev/null | jq_tool -er .html_url)" || url=
  fi
  if [ -n "$url" ]; then echo "issue=$url"; else jq_tool -r '"notice=\(.title)", (.body | split("\n")[] | "notice=\(.)")' <<<"$text"; fi
}

# Tells whether changes to the main branch of the rules are restricted.
rules_protected() {
  if [ "$1" = gitlab ]; then
    gitlab_api "projects/${rules_repository//\//%2F}/repository/branches?per_page=100" 2>/dev/null |
      jq_tool -r 'if any(.[]; .default and .protected) then "yes" else "no" end' || true
  else
    tools "$image" bash -c '
      branch="$(gh api "repos/$1" --jq .default_branch)" || exit 0
      [ "$(gh api "repos/$1/branches/$branch" --jq .protected)" = true ] && { echo yes; exit 0; }
      count="$(gh api "repos/$1/rules/branches/$branch" --jq length)" || count=0
      if [ "$count" -gt 0 ] 2>/dev/null; then echo yes; else echo no; fi' _ "$rules_repository" 2>/dev/null || true
  fi
}

# Sets the address for commits, the same as the service uses for changes in the browser.
find_email() {
  if [ "$1" = gitlab ]; then
    email="$(gitlab_api user | jq_tool -er '.commit_email // .email')"
  else
    email="$(tools "$image" gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
  fi
}

# Makes a branch, runs a function that changes its files, and commits the result.
# Leaves no branch behind when something fails.
rules_branch() {
  local message="$2"; branch="$1"; shift 2
  [ ! -e "$dir/work/$branch" ] || fail "前に作ったブランチ $branch があります。それを main に取り込むか、削除してください。"
  if [ -n "$(in_project git ls-remote --heads origin "refs/heads/$branch")" ]; then
    fail "同じ変更のブランチ $branch が、すでに保存先にあります。ほかの人が作業していないか確認してください。"
  fi
  in_project bash -euc 'tt create "$1" >/dev/null; test -e "work/$1/.git"' _ "$branch" || fail "ブランチを作れませんでした: $branch"
  if ! "$@" "work/$branch" ||
    ! in_project bash -euc '
      cd "work/$1"; git -c core.safecrlf=false add -A
      git -c user.name="$2" -c user.email="$3" commit -q -m "$4"' _ "$branch" "$owner" "$email" "$message"; then
    in_project bash -c 'tt delete "$1" --force --yes' _ "$branch" >/dev/null 2>&1 || true
    fail "変更できませんでした。作りかけのブランチは消しました。"
  fi
  echo "branch=$branch"
}
remove_rules() {
  with_checker -v "$dir:/workspaces/$project" -w "/workspaces/$project/$1" "$image" bash -euc '
    node /checker/rules.js remove .
    tt prompt update --target claude </dev/null >/dev/null 2>&1
    [ ! -e .claude/rules/common-rules.md ]'
}

# Fetches tt-starter with its history, and compares a project with it.
fetch_template() {
  template_cache="${XDG_CACHE_HOME:-$HOME/.cache}/tt-starter/template"
  mkdir -p "$template_cache"
  tools -v "$template_cache:/template" "$image" bash -euc '
    [ -d /template/repo.git ] || git init -q --bare /template/repo.git
    timeout 120 git -C /template/repo.git fetch -q --no-tags "$1" +HEAD:refs/heads/main' _ "https://github.com/$template.git" 2>/dev/null
}
environment() {
  with_checker -v "$template_cache:/template:ro" -v "$here/update-environment.js:/update-environment.js:ro" \
    -v "$dir:/workspaces/$project" -w "/workspaces/$project" "$image" "$@"
}
# "replace" takes the files of tt-starter where the project and tt-starter changed the same place.
merge_environment() {
  environment bash -euc '
    cd "$1"; node /update-environment.js merge /template/repo.git . "$2"
    node /checker/rules.js place-tools .
    # The guide for the AI that writes common rules can be new.
    if [ -f rules/tt-rules.json ]; then tt prompt update --target claude </dev/null >/dev/null 2>&1; fi' _ "$2" "$1"
}

# Runs inside the tools container. Prints the projects whose rules differ from the latest ones.
find_outdated_rules() {
  local root url state commit
  declare -A latest
  git init -q --bare /tmp/rules.git
  for root in /workspaces/*/; do
    root="${root%/}"
    git -C "$root" fetch -q origin main 2>/dev/null </dev/null || continue
    state="$(node /checker/rules.js status "$root")" || continue
    url="$(sed -n 's/^url=//p' <<<"$state")"
    [[ "$url" == https://github.com/* ]] || { [ -n "$TT_GITLAB" ] && [[ "$url" == "$TT_GITLAB"/* ]]; } || continue
    if [ -z "${latest[$url]:-}" ]; then
      latest[$url]=unknown
      if git -C /tmp/rules.git fetch -q --depth 1 --no-tags "$url.git" HEAD 2>/dev/null </dev/null; then
        commit="$(git -C /tmp/rules.git rev-parse FETCH_HEAD)"
        latest[$url]="$(node /checker/rules.js hash /tmp/rules.git "$commit")"
      fi
    fi
    if [ "${latest[$url]}" != unknown ] && ! grep -qx "imported=${latest[$url]}" <<<"$state"; then echo "outdated=${root##*/}"; fi
  done
}

# Prints how a project uses the common rules, only from what is on this PC:
# own, used or none; the source; the day of the check; a branch with a change that is not in
# main yet; and "behind" when origin/main has a newer change than the local main.
rules_state() {
  local root="$1" mark=shared/common-rules/.source.json kind=none url=- day=- pending=- behind=- main time branch newest
  if [ -f "$root/rules/tt-rules.json" ]; then kind=own
  elif [ -f "$root/$mark" ]; then
    kind=used
    url="$(sed -n 's/^  "url": "\([^"]*\)",$/\1/p' "$root/$mark" | head -n 1)"
    day="$(sed -n 's/^  "checkedAt": "\([0-9-]*\)T.*$/\1/p' "$root/$mark" | head -n 1)"
  fi
  # The time of the last change tells also after a squash which side is newer.
  changed() { git -C "$root" log -1 --format=%ct "$1" -- "$mark" 2>/dev/null || true; }
  main="$(changed refs/heads/main)"; main="${main:-0}"
  time="$(changed refs/remotes/origin/main)"
  if [ "${time:-0}" -gt "$main" ]; then behind=behind; main="$time"; fi
  newest="$main"
  for branch in "$root"/work/update-common-rules-*/ "$root"/work/stop-common-rules/; do
    [ -e "$branch/.git" ] || continue
    branch="${branch%/}"; branch="${branch##*/}"
    time="$(changed "refs/heads/$branch")"
    if [ "${time:-0}" -gt "$newest" ]; then newest="$time"; pending="$branch"; fi
  done
  printf 'rules\t%s\t%s\t%s\t%s\t%s\t%s\n' "${root##*/}" "$kind" "${url:--}" "${day:--}" "$pending" "$behind"
}

case "$command" in
  list)
    printf 'src\t%s\ngitlab\t%s\n' "$src" "$gitlab"
    for path in "$src"/*/; do
      path="${path%/}"; name="${path##*/}"
      [ -d "$path/.git" ] && [ -f "$path/.devcontainer/devcontainer.json" ] || continue
      url="$(git -C "$path" remote get-url origin 2>/dev/null || true)"
      printf 'project\t%s\t%s\n' "$name" "${url%.git}"
      printf 'auto\t%s\t%s\n' "$name" "$(auto_approve "$name")"
      rules_state "$path"
      [ -d "$path/work" ] || continue
      find "$path/work" -mindepth 2 -maxdepth 4 -name .git -type f \
        -exec grep -qE '/\.git/worktrees/[^/]+$' {} \; -printf '%h\n' | sort |
        while read -r tree; do printf 'branch\t%s\t%s\n' "$name" "${tree#"$path/work/"}"; done
    done
    ;;
  install-certs)
    # Runs as root. Lets Ubuntu, Docker and the Dev Containers extension trust what Windows trusts.
    [ "$(id -u)" = 0 ] || fail "管理者として実行してください。"
    [ -n "$certificates" ] || fail "Windows に、追加された会社の証明書が見つかりません。"
    command -v update-ca-certificates >/dev/null || fail "Ubuntu に ca-certificates が入っていません。"
    cd /usr/local/share/ca-certificates
    rm -f tt-windows-*.crt
    awk '/BEGIN CERT/{n++} {print > ("tt-windows-" n ".crt")}' "$certificates"
    update-ca-certificates 2>&1 || fail "証明書を入れられませんでした。"
    # Docker reads the certificates only when it starts.
    if ! command -v docker >/dev/null; then :
    elif [ -d /run/systemd/system ]; then systemctl try-restart docker || fail "Docker を再起動できませんでした。PC を再起動してください。"
    elif service docker status >/dev/null 2>&1; then service docker restart || fail "Docker を再起動できませんでした。PC を再起動してください。"; fi
    echo "Ubuntu に会社の証明書を入れました。"
    ;;
  wait-docker)
    # After WSL has been restarted.
    command -v docker >/dev/null || exit 0
    for ((i = 0; i < 30; i++)); do if docker info >/dev/null 2>&1; then exit 0; fi; sleep 1; done
    ;;
  check)
    # Reports the setup state without changing anything.
    echo "uid=$(id -u)"
    probe_network
    if ! command -v docker >/dev/null; then echo "docker=missing"; exit 0; fi
    if ! error="$(docker info 2>&1 >/dev/null)"; then
      case "$error" in *"permission denied"*) echo "docker=denied";; *) echo "docker=stopped";; esac
      exit 0
    fi
    echo "docker=ok"
    echo "gitlab=$gitlab"
    echo "gitlabmode=$gitlab_mode"
    docker image inspect "$image" >/dev/null 2>&1 || exit 0
    if tools "$image" gh auth status >/dev/null 2>&1; then
      echo "login=ok"
      echo "user=$(tools "$image" gh api user --jq .login)"
    else echo "login=no"; fi
    if [ -n "$gitlab" ]; then
      if result="$(require_login gitlab && echo "$owner")"; then echo "gitlabuser=$result"
      else echo "gitlaberror=$result"; fi
    fi
    if tools -e GIT_TERMINAL_PROMPT=0 "$image" timeout 20 git ls-remote -q "https://github.com/$template.git" HEAD >/dev/null 2>&1
    then echo "template=ok"; else echo "template=no"; fi
    ;;
  login)
    prepare_image
    tools -it "$image" gh auth login --hostname github.com --git-protocol https --web
    ;;
  set-gitlab)
    # Remembers the GitLab of this PC. The third argument "insecure" ignores
    # certificate errors, only for this GitLab.
    gitlab="${project%/}"; gitlab_mode="$branch"
    [[ "$gitlab" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || fail "使えない URL です: $gitlab"
    [[ "$gitlab_mode" =~ ^(insecure)?$ ]] || fail "不明な指定です: $gitlab_mode"
    prepare_image
    code=0; probe_gitlab || code=$?
    if [ "$code" = 11 ]; then echo "GitLab の証明書を確認できません: $gitlab"; exit 11; fi
    [ "$code" = 0 ] || fail "GitLab に接続できません: $gitlab（URL、ネットワーク、VPN を確認してください）"
    tools "$image" bash -euc '
      cd ~/.config/glab-cli; host="${TT_GITLAB#*://}"
      printf "[credential \"%s\"]\n\thelper = !/usr/bin/glab auth git-credential\n" "$TT_GITLAB" >gitconfig
      skip=false
      if [ "$1" = insecure ]; then skip=true; printf "[http \"%s\"]\n\tsslVerify = false\n" "$TT_GITLAB" >>gitconfig; fi
      glab config set skip_tls_verify "$skip" --host "$host"
      glab config set api_protocol "${TT_GITLAB%%:*}" --host "$host"
      glab config set git_protocol "${TT_GITLAB%%:*}" --host "$host"' _ "$gitlab_mode" >/dev/null ||
      fail "GitLab の設定を保存できませんでした。"
    mkdir -p "$(dirname "$gitlab_file")"
    printf '%s\n%s\n' "$gitlab" "$gitlab_mode" >"$gitlab_file"
    echo "GitLab を設定しました: $gitlab"
    if user="$(require_login gitlab && echo "$owner")"; then echo "user=$user"; fi
    ;;
  login-gitlab)
    # The token goes only from this console into the login volume.
    [ -n "$gitlab" ] || fail "先に GitLab の URL を設定してください。"
    prepare_image
    echo "GitLab: $gitlab"
    echo "ブラウザで作ったアクセストークンを貼り付けて、Enter を押してください（画面には表示されません）。"
    read -rsp "トークン: " token; echo
    if [ -n "$token" ] && printf '%s' "$token" | tools -i "$image" bash -c '
        glab auth login --hostname "${TT_GITLAB#*://}" --api-protocol "${TT_GITLAB%%:*}" --git-protocol "${TT_GITLAB%%:*}" --stdin' >/dev/null 2>&1 &&
      (require_login gitlab); then echo "ログインしました。"; sleep 2; exit 0; fi
    read -rp "ログインできませんでした。Enter を押すと閉じます。" _; exit 1
    ;;
  repositories)
    prepare_image; service="${project:-github}"; require_login "$service"
    found="$("${service}_repositories")" || fail "リポジトリを調べられませんでした。"
    others=0
    while IFS=$'\t' read -r name kind _; do
      if [ "$kind" = project ]; then echo "repository=$name"; elif [ -n "$name" ]; then others=$((others + 1)); fi
    done <<<"$found"
    echo "others=$others"
    ;;
  find)
    # Tells whether the name is already used on this PC or in a repository that the user can access.
    service="${branch:-github}"; branch=; check_names
    if [ -e "$dir" ]; then echo "local=yes"; exit 0; fi
    prepare_image; require_login "$service"
    found="$("${service}_repositories")" || fail "リポジトリを調べられませんでした。"
    while IFS=$'\t' read -r name _; do
      if [ "${name##*/}" = "$project" ]; then echo "same=$name"; fi
    done <<<"${found,,}"
    ;;
  owners)
    # The user comes first. Also prints the repositories with common rules, and the one used last.
    prepare_image; service="${project:-github}"; require_login "$service"
    echo "owner=$owner"
    found="$("${service}_owners")" || fail "作成先の組織やグループを調べられませんでした。"
    while read -r name; do
      if [[ "$name" =~ $repository_path ]]; then echo "owner=$name"; fi
    done <<<"$found"
    print_rules_repositories "$service"
    ;;
  create-project)
    # The fourth argument is the organization or group. The default is the user. After it can follow
    # "common-rules" to make a project that holds common rules, or "use" with the repository and
    # the checked commit of the rules to put in.
    service="${branch:-github}"; branch=; check_names; target="${4:-}"
    [ -z "$target" ] || [[ "$target" =~ $repository_path ]] || fail "使えない作成先です: $target"
    kind="${5:-}"; [[ "$kind" =~ ^(common-rules|use)?$ ]] || fail "不明な種類です: $kind"
    [ ! -e "$dir" ] || fail "$dir はすでにあります。"
    prepare_image; require_login "$service"
    if [ "$kind" = use ]; then
      set_rules_source "$service" "${6:-}" "${7:-}"; [ -n "$rules_commit" ] || fail "版が指定されていません。"
    fi
    target="${target:-$owner}"; options=()
    if [ "$service" = gitlab ] && [ "$target" != "$owner" ]; then
      id="$(gitlab_api "groups/${target//\//%2F}?with_projects=false" | jq_tool -er .id)" || fail "グループが見つかりません: $target"
      options=(-F "namespace_id=$id")
    fi
    mkdir -p "$src"
    # Prepare everything first, so that a failure leaves nothing on GitHub or GitLab.
    final="$dir"; temporary="$(mktemp -d "$src/.new-XXXXXX")"; trap 'rm -rf "$temporary"' EXIT
    dir="$temporary/$project"
    tools -v "$temporary:/src" -w /src "$image" git clone -q --depth 1 "https://github.com/$template.git" "$project" ||
      fail "ひな形を取得できませんでした: $template"
    in_project bash .devcontainer/setup-project.sh "${kind/#use/}" || fail "Tokotachi の初期ファイルを用意できませんでした。リポジトリはまだ作っていません。"
    if [ "$kind" = use ]; then import_rules . || fail "共通ルールを取り込めませんでした。リポジトリはまだ作っていません。"; fi
    find_email "$service"
    in_project bash -euc '
      rm -rf .git; git init -q -b main; git -c core.safecrlf=false add -A
      git -c user.name="$1" -c user.email="$2" commit -q -m "Initial commit"' _ "$owner" "$email"
    if [ "$service" = gitlab ]; then
      gitlab_api projects --method POST -f name="$project" -f path="$project" -f visibility=private \
        -F remove_source_branch_after_merge=true "${options[@]}" >/dev/null ||
        fail "GitLab にリポジトリを作れませんでした: $target/$project"
      url="$gitlab/$target/$project"
    else
      tools "$image" gh repo create "$target/$project" --private ||
        fail "GitHub にリポジトリを作れませんでした: $target/$project"
      # GitHub deletes a branch once it is merged. Without this only the tidying is missing.
      tools "$image" gh api --silent --method PATCH "repos/$target/$project" -F delete_branch_on_merge=true ||
        echo "マージ後にブランチを自動で消す設定は、入れられませんでした。"
      url="https://github.com/$target/$project"
    fi
    in_project git remote add origin "$url.git"
    mv "$dir" "$final"; dir="$final"
    check_project; place_certificates
    in_project git push -q -u origin main ||
      fail "push に失敗しました。リポジトリと PC のフォルダは作成済みです: $dir"
    mkdir -p "$config"; printf '%s\n' "${rules_repository:-}" >"$config/rules-$service"
    echo "プロジェクトを追加しました: $project"
    ;;
  clone-project)
    # Takes owner/name, on GitLab also group/subgroup/name.
    repository="$project"; project="${repository##*/}"; dir="$src/$project"
    service="${branch:-github}"; branch=
    [[ "$repository" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)+$ ]] || fail "使えないリポジトリ名です: $repository"
    check_names
    [ ! -e "$dir" ] || fail "$dir はすでにあります。"
    prepare_image; require_login "$service"
    mkdir -p "$src"
    if [ "$service" = gitlab ]; then url="$gitlab/$repository"; else url="https://github.com/$repository"; fi
    tools -v "$src:/src" -w /src "$image" git clone "$url.git" "$project"
    check_project; place_certificates
    echo "プロジェクトを追加しました: $project"
    ;;
  add-branch)
    check_names branch; check_project
    [ ! -e "$dir/work/$branch/.git" ] || fail "ブランチはすでにあります: $branch"
    prepare_image; require_login "$(project_service)"
    pull_main; place_certificates
    in_project bash -euc '
      tt create "$1"
      test -e "work/$1/.git"' _ "$branch"
    in_project bash -c "$(declare -f restore_notes)"'; restore_notes "$PWD/work/$1"' _ "$branch" ||
      echo "前のブランチのメモを引き継げませんでした。消さずに残しています。"
    echo "ブランチを追加しました: $branch"
    ;;
  merged)
    # Only informs, so it stays silent when Docker, the image, GitHub or GitLab is not available.
    docker image inspect "$image" >/dev/null 2>&1 || exit 0
    mounts=()
    for path in "$src"/*/work/; do
      path="${path%/work/}"
      [ -d "$path/.git" ] && [ -f "$path/.devcontainer/devcontainer.json" ] || continue
      mounts+=(-v "$path:/workspaces/${path##*/}")
    done
    [ "${#mounts[@]}" -gt 0 ] || exit 0
    tools "${mounts[@]}" "$image" timeout 30 bash -c "$(declare -f merged_requests main_pipeline count_notes find_merged); find_merged" 2>/dev/null || true
    ;;
  delete-merged)
    # Checks again because the branch may have changed after it was listed.
    check_names branch; check_project; prepare_image
    found="$(in_project bash -c "$(declare -f merged_requests main_pipeline count_notes find_merged)"'; find_merged "$1"' _ "$branch")"
    case "$found" in
      merged*) ;;
      kept*) in_project bash -c "$(declare -f count_notes keep_notes)"'; keep_notes "$PWD/work/$1"' _ "$branch" ||
        fail "整理前の知識メモなどを取り出せなかったため、削除しませんでした: $branch"
        echo "整理前の知識メモなどは、次に作るブランチへ引き継ぎます。";;
      *) fail "状態が変わったか、確認できないため、削除しませんでした: $branch";;
    esac
    in_project bash -euc 'tt delete "$1" --force --yes; test ! -e "work/$1"' _ "$branch"
    # So that the list can tell that main has something new.
    in_project timeout 30 git fetch -q origin main 2>/dev/null || true
    echo "マージ済みのブランチを片付けました: $project / $branch"
    ;;
  check-environment)
    # Tells whether tt-starter has a newer development environment, without changing anything.
    check_names; check_project; prepare_image; require_login "$(project_service)"; rules_cache=
    echo "開発環境の新しい版を調べています..."
    fetched=yes; in_project timeout 60 git fetch -q origin main || fetched=no
    for tree in "$dir"/work/update-environment-*/; do
      # A branch that is already in main does not wait for anything.
      if [ -e "$tree/.git" ] && ! git -C "$dir" show origin/main:.devcontainer/.tt-starter 2>/dev/null | cmp -s - "$tree/.devcontainer/.tt-starter"; then
        tree="${tree%/}"; echo "pending=${tree##*/}"; exit 0
      fi
    done
    if [ "$fetched" = no ] || ! fetch_template; then echo "開発環境の新しい版は、調べられませんでした。"; exit 0; fi
    environment node /update-environment.js state /template/repo.git . || echo "開発環境の新しい版は、調べられませんでした。"
    ;;
  update-environment)
    # Arguments: project and, to give up own changes that cannot be combined, "replace".
    # Changes only a new branch, like update-rules.
    mode="$branch"; branch=; check_names; check_project; prepare_image; rules_cache=
    [[ "$mode" =~ ^(replace)?$ ]] || fail "不明な指定です: $mode"
    require_login "$(project_service)"; find_email "$(project_service)"
    fetch_template || fail "tt-starter を取得できませんでした。"
    pull_main; place_certificates
    version="$(tools -v "$template_cache:/template:ro" "$image" git -C /template/repo.git rev-parse main)"
    rules_branch "update-environment-${version:0:8}" "Update the development environment to tt-starter ${version:0:12}" merge_environment "$mode"
    echo "開発環境を新しくしたブランチを作りました: $branch"
    ;;
  update-project)
    # Pulls main, then removes the container so that VS Code creates a new one.
    # Nothing is removed when the pull fails. Files and volumes are kept.
    check_names; check_project; prepare_image; require_login "$(project_service)"
    pull_main; place_certificates
    remove_containers >/dev/null
    echo "main を取り込み、古いコンテナを消しました: $project"
    ;;
  set-auto)
    # Arguments: project, on or off. Used the next time the project is opened.
    mode="$branch"; branch=; check_names; check_project
    case "$mode" in on|off) set_auto_approve "$mode";; *) fail "不明な設定です: $mode";; esac
    ;;
  apply-auto)
    # Runs while VS Code opens the project, because the container may not exist yet and
    # VS Code creates the settings when it connects for the first time.
    check_names; check_project
    for ((i = 0; i < 1200; i++)); do
      # The containers of the launcher itself also mount the folder, but have no VS Code.
      for container in $(docker ps -q --filter "volume=$dir"); do
        docker exec -u vscode "$container" sh -c 'test -e ~/.vscode-server/data/Machine/.writeMachineSettingsMarker' 2>/dev/null || continue
        mode="$(auto_approve "$project")"
        docker exec -u vscode "$container" bash -c "$(declare -f write_approval)"'; write_approval "$1"' _ "$mode" ||
          fail "自動承認の設定を書き込めませんでした: $project"
        echo "applied=$mode"; exit 0
      done
      sleep 1.5
    done
    fail "開発コンテナが起動しないため、自動承認の設定を書き込めませんでした: $project"
    ;;
  check-branch)
    check_names branch; check_project; prepare_image
    # Assign first so that a failing git command stops here instead of reporting 0.
    # The folder can hold another branch, when the AI made or chose one there.
    in_project bash -euo pipefail -c "$(declare -f count_notes merged_requests count_unpushed)"'
      # A broken worktree would silently resolve to the parent repository.
      [ "$(git -C "work/$1" rev-parse --show-toplevel)" = "$PWD/work/$1" ] || { echo "作業フォルダが壊れています: work/$1"; exit 1; }
      dirty=$(git -C "work/$1" status --porcelain | wc -l)
      head=$(git -C "work/$1" rev-parse HEAD)
      commits=("$head"); if git show-ref -q --verify "refs/heads/$1"; then commits+=("refs/heads/$1"); fi
      unpushed=$(count_unpushed "${commits[@]}")
      printf "dirty=%s\n%s\nstash=0\nhead=%s\n" "$dirty" "$unpushed" "$head"
      current=$(git -C "work/$1" symbolic-ref --short -q HEAD || true)
      if [ "$current" != "$1" ]; then echo "current=${current:-（なし）}"; fi
      count_notes "$PWD/work/$1"' _ "$branch"
    ;;
  delete-branch)
    # The fourth argument is the commit that check-branch reported, so that nothing newer is lost.
    check_names branch; check_project; prepare_image
    [[ "${4:-}" =~ ^[0-9a-f]{40,64}$ ]] || fail "削除するコミットが指定されていません。"
    in_project bash -euc '
      tree="$PWD/work/$1"
      [ "$(git -C "$tree" rev-parse --show-toplevel)" = "$tree" ]
      [ "$(git -C "$tree" rev-parse HEAD)" = "$2" ] || { echo "確認のあとに内容が変わったため、削除しませんでした: $1"; exit 1; }
      current=$(git -C "$tree" symbolic-ref --short -q HEAD || true)
      if [ "$current" = "$1" ]; then tt delete "$1" --force --yes
      else
        # tt knows only a folder that holds the branch of the same name.
        git worktree remove --force "$tree"
        for name in "$current" "$1"; do
          if [ -n "$name" ] && [ "$name" != main ] && git show-ref -q --verify "refs/heads/$name"; then git branch -D "$name"; fi
        done
      fi
      test ! -e "$tree"' _ "$branch" "$4"
    echo "ブランチを削除しました: $branch"
    ;;
  check-project)
    check_names; check_project; prepare_image
    in_project bash -euo pipefail -c "$(declare -f count_notes merged_requests count_unpushed)"'
      dirty=0; notes=0; matters=0; heads=()
      trees=$(git worktree list --porcelain | sed -n "s/^worktree //p")
      while read -r tree; do
        [ "$(git -C "$tree" rev-parse --show-toplevel)" = "$tree" ] || { echo "作業フォルダが壊れています: $tree"; exit 1; }
        count=$(git -C "$tree" status --porcelain | wc -l)
        dirty=$((dirty + count))
        counts=$(count_notes "$tree")
        count=${counts#notes=}; notes=$((notes + ${count%%[!0-9]*}))
        matters=$((matters + ${counts##*=}))
        heads+=("$(git -C "$tree" rev-parse HEAD)")
      done <<<"$trees"
      # What keep_notes kept for the next branch.
      if [ -d .git/tt-starter-notes ]; then
        notes=$((notes + $(find .git/tt-starter-notes -name "*.json" | wc -l)))
        matters=$((matters + $(find .git/tt-starter-notes -name "backlog-*" | wc -l)))
      fi
      unpushed=$(count_unpushed --branches "${heads[@]}")
      stash=$(git stash list | wc -l)
      printf "dirty=%s\n%s\nstash=%s\nnotes=%s\nmatters=%s\n" "$dirty" "$unpushed" "$stash" "$notes" "$matters"'
    ;;
  rules-repositories)
    prepare_image; service="${project:-github}"; require_login "$service"
    print_rules_repositories "$service"
    ;;
  login-ai)
    prepare_image; rules_cache=
    echo "Claude Code にログインします。表示された URL をブラウザで開き、画面の案内に従ってください。"
    with_checker -it "$image" claude auth login || { read -rp "ログインできませんでした。Enter を押すと閉じます。" _; exit 1; }
    ;;
  check-rules)
    # Arguments: service, repository of the rules and, to compare with what it uses, a project.
    # Prints the result. Rules that do not pass are reported to the administrators.
    service="$project"; repository="$branch"; branch=; project="${4:-}"; dir="$src/$project"
    options=()
    if [ -n "$project" ]; then check_names; check_project; options=(-v "$dir:/project"); fi
    prepare_image; require_login "$service"; set_rules_source "$service" "$repository" ""
    echo "共通ルールを取得しています..."
    fetch_rules || fail "共通ルールを取得できませんでした: $rules_url"
    if [ -n "$project" ]; then in_project timeout 60 git fetch -q origin main || fail "main の最新の状態を調べられませんでした。"; fi
    echo "安全か検査しています（1 分ほどかかることがあります）..."
    code=0
    result="$(with_checker "${options[@]}" "$image" node /checker/rules.js inspect /cache "$rules_commit" ${project:+/project})" || code=$?
    if [ "$code" != 0 ]; then echo "$result"; exit "$code"; fi
    printf '%s\n' "$result"
    if grep -qx 'verdict=ok' <<<"$result"; then
      echo "protected=$(rules_protected "$service")"
    else report_rules "$service"; fi
    ;;
  rules-news)
    # Only informs, like "merged".
    docker image inspect "$image" >/dev/null 2>&1 || exit 0
    mounts=()
    for path in "$src"/*/; do
      path="${path%/}"
      [ -d "$path/.git" ] && [ -f "$path/shared/common-rules/.source.json" ] || continue
      mounts+=(-v "$path:/workspaces/${path##*/}")
    done
    [ "${#mounts[@]}" -gt 0 ] || exit 0
    rules_cache=
    with_checker "${mounts[@]}" "$image" timeout 40 bash -c "$(declare -f find_outdated_rules); find_outdated_rules" 2>/dev/null || true
    ;;
  update-rules)
    # Arguments: project, service, repository and checked commit of the rules.
    # Changes only a new branch, so that the change goes through the usual review.
    service="$branch"; branch=; check_names; check_project; prepare_image
    set_rules_source "$service" "${4:-}" "${5:-}"; [ -n "$rules_commit" ] || fail "版が指定されていません。"
    require_login "$(project_service)"; find_email "$(project_service)"
    pull_main; place_certificates
    rules_branch "update-common-rules-${rules_commit:0:8}" "Update the common rules to ${rules_commit:0:12}" import_rules
    echo "共通ルールを入れたブランチを作りました: $branch"
    # An older environment does not read the list of software.
    if grep -q '^  "tools": {' "$dir/work/$branch/shared/common-rules/.source.json" &&
      ! grep -q '"./common-tools"' "$dir/.devcontainer/devcontainer.json"; then echo "environment=old"; fi
    ;;
  stop-rules)
    check_names; check_project; prepare_image; rules_cache=
    require_login "$(project_service)"; find_email "$(project_service)"
    pull_main; place_certificates
    [ -d "$dir/shared/common-rules" ] || fail "このプロジェクトの main に、共通ルールはありません。"
    rules_branch stop-common-rules "Stop using the common rules" remove_rules
    echo "共通ルールを外したブランチを作りました: $branch"
    ;;
  delete-project)
    # Deletes only the local folder, its containers and the Docker data inside them.
    # GitHub, GitLab and the shared login volumes are left untouched.
    check_names; check_project
    volumes="$(remove_containers)"
    for volume in $(grep -E '^dind-var-lib-(docker|containerd)-' <<<"$volumes" | sort -u); do
      docker volume rm "$volume" >/dev/null || echo "消せなかったボリュームがあります: $volume"
    done
    rm -rf -- "${dir:?}"
    set_auto_approve off
    echo "PC から削除しました: $project"
    ;;
  *) fail "不明な操作です: $command";;
esac
