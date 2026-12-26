#!/usr/bin/env bash
# Backend of the Windows launcher. Runs in WSL and manages projects under ~/src.
# Exit code 10 means that a GitHub login is required.
set -euo pipefail
src="${TT_SRC_DIR:-$HOME/src}"
template="${TT_TEMPLATE:-nao2000com/tt-starter}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# The single-file launcher places the Dockerfile next to this script.
dockerfile="$here/Dockerfile"
[ -f "$dockerfile" ] || dockerfile="$here/../../.devcontainer/Dockerfile"
image="tt-starter-tools:$(sha256sum "$dockerfile" | cut -c1-12)"
command="${1:-}"; project="${2:-}"; branch="${3:-}"
dir="$src/$project"

fail() { echo "$1"; exit 1; }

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

prepare_image() {
  [ "$(id -u)" = 1000 ] || fail "WSL のユーザー ID が 1000 ではないため、対応していません。"
  docker info >/dev/null 2>&1 || fail "Docker を使えません。「セットアップ確認」を開いてください。"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "道具のイメージを準備しています（初回は数分かかります）..."
    docker build -q -t "$image" - <"$dockerfile" >/dev/null
  fi
}

tools() { docker run --rm -u vscode -v tt-starter-gh:/home/vscode/.config/gh "$@"; }
# Worktrees record absolute paths, so use the same path as in the Dev Container.
in_project() { tools -v "$dir:/workspaces/$project" -w "/workspaces/$project" "$image" "$@"; }

require_login() {
  tools "$image" gh auth status >/dev/null 2>&1 || { echo "GitHub へのログインが必要です。"; exit 10; }
  owner="$(tools "$image" gh api user --jq .login)"
}

# Prints every repository that the user can access, including invited and organization
# ones: owner/name, and "project" when it can be opened with this launcher.
github_repositories() {
  tools "$image" gh api graphql --paginate -f query='
    query($endCursor: String) { viewer { repositories(first: 100, after: $endCursor,
      affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER],
      ownerAffiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER],
      orderBy: {field: PUSHED_AT, direction: DESC}) {
        pageInfo { hasNextPage endCursor }
        nodes { nameWithOwner isTemplate isArchived
          object(expression: "HEAD:.devcontainer/devcontainer.json") { id } } } } }' \
    --jq '.data.viewer.repositories.nodes[]
      | [.nameWithOwner, if .object != null and (.isTemplate or .isArchived | not) then "project" else "other" end] | @tsv'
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

# Runs inside the tools container. Prints the branches that can be deleted without
# losing work: the pull request into main is merged, it contains the local HEAD,
# and nothing is uncommitted. Anything uncertain is left out.
find_merged() {
  local only="${1:-}" root tree branch head changes prs number oid ignored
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
      prs="$(gh pr list --head "$branch" --base main --state merged --json number,headRefOid,isCrossRepository \
        --jq '.[] | select(.isCrossRepository | not) | "\(.number) \(.headRefOid)"' </dev/null)" || continue
      while read -r number oid; do
        [ -n "$oid" ] || continue
        if [ "$head" != "$oid" ]; then
          # Others may have pushed to the pull request after this PC did.
          git cat-file -e "$oid" 2>/dev/null || git fetch -q origin "refs/pull/$number/head" </dev/null || continue
          git merge-base --is-ancestor "$head" "$oid" || continue
        fi
        ignored="$(git -C "$tree" -c core.quotePath=false status --porcelain --ignored | sed -n 's/^!! //p' | paste -sd '|')"
        printf 'merged\t%s\t%s\t%s\n' "${root##*/}" "$branch" "$ignored"
        break
      done <<<"$prs"
    done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
  done
}

case "$command" in
  list)
    printf 'src\t%s\n' "$src"
    for path in "$src"/*/; do
      path="${path%/}"; name="${path##*/}"
      [ -d "$path/.git" ] && [ -f "$path/.devcontainer/devcontainer.json" ] || continue
      url="$(git -C "$path" remote get-url origin 2>/dev/null || true)"
      printf 'project\t%s\t%s\n' "$name" "${url%.git}"
      [ -d "$path/work" ] || continue
      find "$path/work" -mindepth 2 -maxdepth 4 -name .git -type f \
        -exec grep -qE '/\.git/worktrees/[^/]+$' {} \; -printf '%h\n' | sort |
        while read -r tree; do printf 'branch\t%s\t%s\n' "$name" "${tree#"$path/work/"}"; done
    done
    ;;
  wait-extension)
    # Waits until a VS Code window that opens from now on has started the extension.
    # The extension host creates one log folder per extension when it starts it.
    check_names; check_project
    [[ "$branch" =~ ^[A-Za-z0-9.-]+$ ]] || fail "拡張機能の名前が正しくありません。"
    started="$(date +%s)"
    while [ $(($(date +%s) - started)) -lt 1200 ]; do
      sleep 2
      id="$(docker ps -q --filter "label=devcontainer.config_file=$dir/.devcontainer/devcontainer.json" | head -n 1)" || continue
      [ -n "$id" ] || continue
      found="$(docker exec "$id" find /home/vscode/.vscode-server/data/logs -mindepth 3 -maxdepth 3 \
        -name "$branch" -newermt "@$started" 2>/dev/null)" || continue
      if [ -n "$found" ]; then exit 0; fi
    done
    exit 1
    ;;
  check)
    # Reports the setup state without changing anything.
    echo "uid=$(id -u)"
    if ! command -v docker >/dev/null; then echo "docker=missing"; exit 0; fi
    if ! error="$(docker info 2>&1 >/dev/null)"; then
      case "$error" in *"permission denied"*) echo "docker=denied";; *) echo "docker=stopped";; esac
      exit 0
    fi
    echo "docker=ok"
    docker image inspect "$image" >/dev/null 2>&1 || exit 0
    tools "$image" gh auth status >/dev/null 2>&1 || { echo "login=no"; exit 0; }
    echo "login=ok"
    echo "user=$(tools "$image" gh api user --jq .login)"
    if tools "$image" gh api "repos/$template" --silent >/dev/null 2>&1; then echo "template=ok"; else echo "template=no"; fi
    ;;
  login)
    prepare_image
    tools -it "$image" gh auth login --hostname github.com --git-protocol https --web
    ;;
  repositories)
    prepare_image; require_login
    found="$(github_repositories)" || fail "GitHub のリポジトリを調べられませんでした。"
    while IFS=$'\t' read -r name kind; do
      if [ "$kind" = project ]; then echo "repository=$name"; fi
    done <<<"$found"
    ;;
  find)
    # Tells whether the name is already used on this PC or in a repository that the user can access.
    check_names
    if [ -e "$dir" ]; then echo "local=yes"; exit 0; fi
    prepare_image; require_login
    found="$(github_repositories)" || fail "GitHub のリポジトリを調べられませんでした。"
    echo "owner=$owner"
    while IFS=$'\t' read -r name _; do
      if [ "${name#*/}" = "$project" ]; then echo "same=$name"; fi
    done <<<"${found,,}"
    ;;
  create-project)
    check_names
    [ ! -e "$dir" ] || fail "$dir はすでにあります。"
    prepare_image; require_login
    mkdir -p "$src"
    # Prepare everything first, so that a failure leaves nothing on GitHub.
    final="$dir"; temporary="$(mktemp -d "$src/.new-XXXXXX")"; trap 'rm -rf "$temporary"' EXIT
    dir="$temporary/$project"
    tools -v "$temporary:/src" -w /src "$image" git clone -q --depth 1 "https://github.com/$template.git" "$project" ||
      fail "ひな形を取得できませんでした: $template"
    in_project bash .devcontainer/setup-project.sh || fail "Tokotachi の初期ファイルを用意できませんでした。GitHub には何も作っていません。"
    email="$(tools "$image" gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
    in_project bash -euc '
      rm -rf .git; git init -q -b main; git add -A
      git -c user.name="$1" -c user.email="$2" commit -q -m "Initial commit"' _ "$owner" "$email"
    tools "$image" gh repo create "$owner/$project" --private
    in_project git remote add origin "https://github.com/$owner/$project.git"
    mv "$dir" "$final"; dir="$final"
    check_project
    in_project git push -q -u origin main ||
      fail "GitHub への push に失敗しました。リポジトリと PC のフォルダは作成済みです: $dir"
    echo "プロジェクトを追加しました: $project"
    ;;
  clone-project)
    # Takes owner/name.
    repository="$project"; project="${repository#*/}"; dir="$src/$project"
    [[ "$repository" =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[^/]+$ ]] || fail "使えないリポジトリ名です: $repository"
    check_names
    [ ! -e "$dir" ] || fail "$dir はすでにあります。"
    prepare_image; require_login
    mkdir -p "$src"
    tools -v "$src:/src" -w /src "$image" gh repo clone "$repository"
    check_project
    echo "プロジェクトを追加しました: $project"
    ;;
  add-branch)
    check_names branch; check_project
    [ ! -e "$dir/work/$branch/.git" ] || fail "ブランチはすでにあります: $branch"
    prepare_image; require_login
    pull_main
    in_project bash -euc '
      tt create "$1"
      test -e "work/$1/.git"' _ "$branch"
    echo "ブランチを追加しました: $branch"
    ;;
  merged)
    # Only informs, so it stays silent when Docker, the image or GitHub is not available.
    docker image inspect "$image" >/dev/null 2>&1 || exit 0
    mounts=()
    for path in "$src"/*/work/; do
      path="${path%/work/}"
      [ -d "$path/.git" ] && [ -f "$path/.devcontainer/devcontainer.json" ] || continue
      mounts+=(-v "$path:/workspaces/${path##*/}")
    done
    [ "${#mounts[@]}" -gt 0 ] || exit 0
    tools "${mounts[@]}" "$image" timeout 30 bash -c "$(declare -f find_merged); find_merged" 2>/dev/null || true
    ;;
  delete-merged)
    # Checks again because the branch may have changed after it was listed.
    check_names branch; check_project; prepare_image
    found="$(in_project bash -c "$(declare -f find_merged)"'; find_merged "$1"' _ "$branch")"
    [ -n "$found" ] || fail "状態が変わったか、確認できないため、削除しませんでした: $branch"
    in_project bash -euc 'tt delete "$1" --force --yes; test ! -e "work/$1"' _ "$branch"
    echo "マージ済みのブランチを片付けました: $project / $branch"
    ;;
  update-project)
    # Pulls main, then removes the container so that VS Code creates a new one.
    # Nothing is removed when the pull fails. Files and volumes are kept.
    check_names; check_project; prepare_image; require_login
    pull_main
    remove_containers >/dev/null
    echo "main を取り込み、古いコンテナを消しました: $project"
    ;;
  check-branch)
    check_names branch; check_project; prepare_image
    # Assign first so that a failing git command stops here instead of reporting 0.
    in_project bash -euo pipefail -c '
      # A broken worktree would silently resolve to the parent repository.
      [ "$(git -C "work/$1" rev-parse --show-toplevel)" = "$PWD/work/$1" ] || { echo "作業フォルダが壊れています: work/$1"; exit 1; }
      dirty=$(git -C "work/$1" status --porcelain | wc -l)
      head=$(git -C "work/$1" rev-parse HEAD)
      unpushed=$(git rev-list --count "$1" "$head" --not --remotes)
      printf "dirty=%s\nunpushed=%s\nstash=0\n" "$dirty" "$unpushed"' _ "$branch"
    ;;
  delete-branch)
    check_names branch; check_project; prepare_image
    in_project bash -euc 'tt delete "$1" --force --yes; test ! -e "work/$1"' _ "$branch"
    echo "ブランチを削除しました: $branch"
    ;;
  check-project)
    check_names; check_project; prepare_image
    in_project bash -euo pipefail -c '
      dirty=0; heads=()
      trees=$(git worktree list --porcelain | sed -n "s/^worktree //p")
      while read -r tree; do
        [ "$(git -C "$tree" rev-parse --show-toplevel)" = "$tree" ] || { echo "作業フォルダが壊れています: $tree"; exit 1; }
        count=$(git -C "$tree" status --porcelain | wc -l)
        dirty=$((dirty + count))
        heads+=("$(git -C "$tree" rev-parse HEAD)")
      done <<<"$trees"
      unpushed=$(git rev-list --count --branches "${heads[@]}" --not --remotes)
      stash=$(git stash list | wc -l)
      printf "dirty=%s\nunpushed=%s\nstash=%s\n" "$dirty" "$unpushed" "$stash"'
    ;;
  delete-project)
    # Deletes only the local folder, its containers and the Docker data inside them.
    # GitHub and the shared login volumes are left untouched.
    check_names; check_project
    volumes="$(remove_containers)"
    for volume in $(grep -E '^dind-var-lib-(docker|containerd)-' <<<"$volumes" | sort -u); do
      docker volume rm "$volume" >/dev/null || echo "消せなかったボリュームがあります: $volume"
    done
    rm -rf -- "${dir:?}"
    echo "PC から削除しました: $project"
    ;;
  *) fail "不明な操作です: $command";;
esac
