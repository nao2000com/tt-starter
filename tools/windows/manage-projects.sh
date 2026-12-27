#!/usr/bin/env bash
# Backend of the Windows launcher. Runs in WSL and manages projects under ~/src.
# Exit codes: 10 = GitHub login required, 11 = certificate of GitLab not trusted,
# 12 = GitLab login required.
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
command="${1:-}"; project="${2:-}"; branch="${3:-}"
dir="$src/$project"

# The GitLab of this PC: the URL, and "insecure" on the second line when the user
# decided to ignore certificate errors.
gitlab_file="${XDG_CONFIG_HOME:-$HOME/.config}/tt-starter/gitlab"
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

prepare_image() {
  [ "$(id -u)" = 1000 ] || fail "WSL のユーザー ID が 1000 ではないため、対応していません。"
  docker info >/dev/null 2>&1 || fail "Docker を使えません。「セットアップ確認」を開いてください。"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    echo "道具のイメージを準備しています（初回は数分かかります）..."
    local context log
    context="$(mktemp -d)"; log="$context.log"
    cp "$dockerfile" "$context/Dockerfile"
    if [ -n "$certificates" ]; then cp "$certificates" "$context/"; fi
    if ! docker build -t "$image" "$context" >"$log" 2>&1; then
      tail -n 5 "$log"
      if grep -qiE 'x509|certificate' "$log"; then
        echo "証明書のエラーです。Ubuntu にも会社の証明書を入れて、Docker を再起動する必要があります。"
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

gitlab_api() { tools "$image" timeout 60 glab api --hostname "${gitlab#*://}" "$@"; }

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

# The same for GitLab. Paths can have more than two parts because groups can be nested.
gitlab_repositories() {
  gitlab_api graphql --paginate -f query='
    query($endCursor: String) { projects(membership: true, first: 50, after: $endCursor, sort: "latest_activity_desc") {
        pageInfo { hasNextPage endCursor }
        nodes { fullPath archived
          repository { blobs(paths: [".devcontainer/devcontainer.json"]) { nodes { path } } } } } }' |
    jq_tool -r '.data.projects.nodes[]
      | [.fullPath, if (.repository.blobs.nodes // [] | length) > 0 and (.archived | not) then "project" else "other" end] | @tsv'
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
    timeout 10 glab api --hostname "${TT_GITLAB#*://}" \
      "projects/${path//\//%2F}/merge_requests?state=merged&target_branch=main&per_page=100&source_branch=${1//\//%2F}" |
      jq -r '.[] | select(.source_project_id == .target_project_id) | "\(.sha) refs/merge-requests/\(.iid)/head"'
  else
    gh pr list --head "$1" --base main --state merged --json number,headRefOid,isCrossRepository \
      --jq '.[] | select(.isCrossRepository | not) | "\(.headRefOid) refs/pull/\(.number)/head"'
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

# Runs inside the tools container. Prints the branches that can be deleted without
# losing work: the pull request into main is merged, it contains the local HEAD,
# and nothing is uncommitted. Anything uncertain is left out. Branches with things that
# count_notes finds are printed as "kept".
find_merged() {
  local only="${1:-}" root tree branch head changes requests oid ref ignored kind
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
      while read -r oid ref; do
        [ -n "$oid" ] || continue
        if [ "$head" != "$oid" ]; then
          # Others may have pushed to the pull request after this PC did.
          git cat-file -e "$oid" 2>/dev/null || git fetch -q origin "$ref" </dev/null || continue
          git merge-base --is-ancestor "$head" "$oid" || continue
        fi
        ignored="$(git -C "$tree" -c core.quotePath=false status --porcelain --ignored | sed -n 's/^!! //p' | paste -sd '|')"
        kind=merged; [ "$(count_notes "$tree")" = $'notes=0\nmatters=0' ] || kind=kept
        printf '%s\t%s\t%s\t%s\n' "$kind" "${root##*/}" "$branch" "$ignored"
        break
      done <<<"$requests"
    done < <(git worktree list --porcelain | sed -n 's/^worktree //p')
  done
}

case "$command" in
  list)
    printf 'src\t%s\ngitlab\t%s\n' "$src" "$gitlab"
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
    while IFS=$'\t' read -r name kind; do
      if [ "$kind" = project ]; then echo "repository=$name"; fi
    done <<<"$found"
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
    # The user comes first.
    prepare_image; service="${project:-github}"; require_login "$service"
    echo "owner=$owner"
    found="$("${service}_owners")" || fail "作成先の組織やグループを調べられませんでした。"
    while read -r name; do
      if [[ "$name" =~ $repository_path ]]; then echo "owner=$name"; fi
    done <<<"$found"
    ;;
  create-project)
    # The fourth argument is the organization or group. The default is the user.
    service="${branch:-github}"; branch=; check_names; target="${4:-}"
    [ -z "$target" ] || [[ "$target" =~ $repository_path ]] || fail "使えない作成先です: $target"
    [ ! -e "$dir" ] || fail "$dir はすでにあります。"
    prepare_image; require_login "$service"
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
    in_project bash .devcontainer/setup-project.sh || fail "Tokotachi の初期ファイルを用意できませんでした。リポジトリはまだ作っていません。"
    if [ "$service" = gitlab ]; then
      email="$(gitlab_api user | jq_tool -er '.commit_email // .email')"
    else
      email="$(tools "$image" gh api user --jq '"\(.id)+\(.login)@users.noreply.github.com"')"
    fi
    in_project bash -euc '
      rm -rf .git; git init -q -b main; git add -A
      git -c user.name="$1" -c user.email="$2" commit -q -m "Initial commit"' _ "$owner" "$email"
    if [ "$service" = gitlab ]; then
      gitlab_api projects --method POST -f name="$project" -f path="$project" -f visibility=private "${options[@]}" >/dev/null ||
        fail "GitLab にリポジトリを作れませんでした: $target/$project"
      url="$gitlab/$target/$project"
    else
      tools "$image" gh repo create "$target/$project" --private ||
        fail "GitHub にリポジトリを作れませんでした: $target/$project"
      url="https://github.com/$target/$project"
    fi
    in_project git remote add origin "$url.git"
    mv "$dir" "$final"; dir="$final"
    check_project; place_certificates
    in_project git push -q -u origin main ||
      fail "push に失敗しました。リポジトリと PC のフォルダは作成済みです: $dir"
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
    tools "${mounts[@]}" "$image" timeout 30 bash -c "$(declare -f merged_requests count_notes find_merged); find_merged" 2>/dev/null || true
    ;;
  delete-merged)
    # Checks again because the branch may have changed after it was listed.
    check_names branch; check_project; prepare_image
    found="$(in_project bash -c "$(declare -f merged_requests count_notes find_merged)"'; find_merged "$1"' _ "$branch")"
    [[ "$found" == merged* ]] || fail "状態が変わったか、確認できないため、削除しませんでした: $branch"
    in_project bash -euc 'tt delete "$1" --force --yes; test ! -e "work/$1"' _ "$branch"
    echo "マージ済みのブランチを片付けました: $project / $branch"
    ;;
  update-project)
    # Pulls main, then removes the container so that VS Code creates a new one.
    # Nothing is removed when the pull fails. Files and volumes are kept.
    check_names; check_project; prepare_image; require_login "$(project_service)"
    pull_main; place_certificates
    remove_containers >/dev/null
    echo "main を取り込み、古いコンテナを消しました: $project"
    ;;
  check-branch)
    check_names branch; check_project; prepare_image
    # Assign first so that a failing git command stops here instead of reporting 0.
    in_project bash -euo pipefail -c "$(declare -f count_notes)"'
      # A broken worktree would silently resolve to the parent repository.
      [ "$(git -C "work/$1" rev-parse --show-toplevel)" = "$PWD/work/$1" ] || { echo "作業フォルダが壊れています: work/$1"; exit 1; }
      dirty=$(git -C "work/$1" status --porcelain | wc -l)
      head=$(git -C "work/$1" rev-parse HEAD)
      unpushed=$(git rev-list --count "$1" "$head" --not --remotes)
      printf "dirty=%s\nunpushed=%s\nstash=0\n" "$dirty" "$unpushed"
      count_notes "$PWD/work/$1"' _ "$branch"
    ;;
  delete-branch)
    check_names branch; check_project; prepare_image
    in_project bash -euc 'tt delete "$1" --force --yes; test ! -e "work/$1"' _ "$branch"
    echo "ブランチを削除しました: $branch"
    ;;
  check-project)
    check_names; check_project; prepare_image
    in_project bash -euo pipefail -c "$(declare -f count_notes)"'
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
      unpushed=$(git rev-list --count --branches "${heads[@]}" --not --remotes)
      stash=$(git stash list | wc -l)
      printf "dirty=%s\nunpushed=%s\nstash=%s\nnotes=%s\nmatters=%s\n" "$dirty" "$unpushed" "$stash" "$notes" "$matters"'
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
    echo "PC から削除しました: $project"
    ;;
  *) fail "不明な操作です: $command";;
esac
