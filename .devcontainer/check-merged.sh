#!/usr/bin/env bash
# Tells whether the pull request (GitLab: merge request) of the current branch into main is
# already merged, so that nobody goes on working where the changes would not reach main.
# Prints state=active, merged, or leftover (merged, but something was added afterwards), and
# how the workflows that the merge started in main went: pipeline=ok, running, failed or nothing.
# With --hook it answers Claude Code and GitHub Copilot, which both read .claude/settings.json,
# before a request is handled, and stops the request.
# Whenever something is uncertain, such as no network, the answer is "active".
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 0

# Prints for each request: opened or merged, last commit, commit in main, time of the merge, reference.
requests() {
  local url host path
  url="$(git remote get-url origin)" || return 1
  case "$url" in
    https://github.com/*)
      timeout 10 gh pr list --head "$1" --base main --state all --json number,state,headRefOid,mergedAt,mergeCommit,isCrossRepository \
        --jq '.[] | select(.isCrossRepository | not) | select(.state != "CLOSED")
          | [if .state == "OPEN" then "opened" else "merged" end, .headRefOid, .mergeCommit.oid // "-",
             (.mergedAt // "1970-01-01T00:00:00Z" | fromdate), "refs/pull/\(.number)/head"] | @tsv';;
    http://*|https://*)
      path="${url#*://}"; host="${path%%/*}"; path="${path#*/}"; path="${path%.git}"
      timeout 10 env GITLAB_HOST="${host##*@}" glab api \
        "projects/${path//\//%2F}/merge_requests?target_branch=main&per_page=100&source_branch=${1//\//%2F}" |
        jq -r '.[] | select(.source_project_id == .target_project_id) | select(.state == "opened" or .state == "merged")
          | [.state, .sha // "-", .merge_commit_sha // .squash_commit_sha // "-",
             (.merged_at // "1970-01-01T00:00:00Z"
               | capture("^(?<at>[0-9T:-]{19})(\\.[0-9]+)?(Z|(?<sign>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2}))$")
               | (.at + "Z" | fromdate) - (if .sign == "-" then -60 else 60 end) * ((.h // "0" | tonumber) * 60 + (.m // "0" | tonumber))),
             "refs/merge-requests/\(.iid)/head"] | @tsv';;
    *) return 1;;
  esac
}

# Prints ok, running or failed, the name and the address. A later run in main counts instead,
# because it contains the same change. Argument: the commit in main.
find_pipeline() {
  local url host path
  url="$(git remote get-url origin)" || return 1
  case "$url" in
    https://github.com/*)
      timeout 10 gh run list --branch main --event push --limit 100 --json headSha,status,conclusion,workflowName,url |
        jq -r --arg sha "$1" '. as $runs | [$runs[] | select(.headSha == $sha) | .workflowName] | unique
          | map(. as $name | first($runs[] | select(.workflowName == $name)))
          | map([if .status != "completed" then "running" elif IN(.conclusion; "success", "skipped", "neutral") then "ok" else "failed" end, .workflowName, .url])
          | (map(select(.[0] == "failed")) + map(select(.[0] == "running")) + .)[0] // empty | @tsv';;
    http://*|https://*)
      path="${url#*://}"; host="${path%%/*}"; path="${path#*/}"; path="${path%.git}"
      timeout 10 env GITLAB_HOST="${host##*@}" glab api "projects/${path//\//%2F}/pipelines?ref=main&per_page=100" |
        jq -r --arg sha "$1" 'map(select(.source == "push")) | if any(.sha == $sha) then .[0] else empty end
          | [if IN(.status; "success", "skipped") then "ok" elif IN(.status; "failed", "canceled") then "failed" else "running" end, "CI/CD", .web_url] | @tsv';;
  esac
}

find_state() {
  local found created last landed time ref status
  state=active; base=; landing=
  branch="$(git symbolic-ref --short -q HEAD)" || return
  case "$branch" in main|master) return;; esac
  found="$(requests "$branch" 2>/dev/null </dev/null)" || return
  # Somebody is already bringing the rest into main.
  if grep -q '^opened' <<<"$found"; then return; fi
  # A new branch may have the name of an old one.
  created="$(git reflog show --date=unix --format=%gd "refs/heads/$branch" 2>/dev/null | tail -n 1 | sed 's/.*@{\([0-9]*\)}$/\1/')"
  while IFS=$'\t' read -r _ last landed time ref; do
    [ -n "$ref" ] || continue
    if [ -n "$created" ] && [ "$created" -gt "$time" ]; then continue; fi
    git cat-file -e "$last" 2>/dev/null || timeout 10 git fetch -q origin "$ref" </dev/null 2>/dev/null || continue
    if git merge-base --is-ancestor HEAD "$last"; then
      if [ -n "$(git status --porcelain)" ]; then state=leftover; else state=merged; fi
    elif git merge-base --is-ancestor "$last" HEAD && ! git merge-base --is-ancestor "$landed" HEAD 2>/dev/null; then state=leftover
    else continue; fi
    base="$last"; landing="$landed"; if [ "$landing" = - ]; then landing="$last"; fi; return
  done <<<"$found"
}

find_state
if [ "${1:-}" != --hook ]; then
  pipeline=; name=; address=
  if [ "$state" != active ]; then IFS=$'\t' read -r pipeline name address < <(find_pipeline "$landing" 2>/dev/null </dev/null); fi
  printf 'state=%s\nbranch=%s\nbase=%s\npipeline=%s\npipelineName=%s\npipelineUrl=%s\n' "$state" "$branch" "$base" "$pipeline" "$name" "$address"
  exit 0
fi
[ "$state" != active ] || exit 0
reason="【このブランチでの作業は終わりです】$branch は、すでに main にマージ済みです。依頼は実行していません。
ここで作業を続けても、変更は main に入りません。
1. この VS Code を閉じます。
2. ランチャーで、右の「追加...」から新しいブランチを作ります。
3. 新しいブランチを VS Code で開き、もう一度依頼してください。"
if [ "$state" = leftover ]; then reason="$reason
マージのあとに加えた変更が残っています。閉じる前に、左の Tokotachi メニューの「残りの変更を引き継ぐ」を押してください。"; fi
jq -n --arg reason "$reason" '{decision: "block", reason: $reason}'
