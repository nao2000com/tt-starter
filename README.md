# tt-starter

[Tokotachi（tt）](https://github.com/axsh/tokotachi) と Claude Code を、開くだけで全員が同じ環境で使えるようにするテンプレートリポジトリです。

個人が作った非公式のもので、Tokotachi の開発元（axsh）や、Anthropic、GitHub とは関係ありません。不具合をそれぞれの公式の窓口に問い合わせないでください。

- 開発環境は Dev Container にまとめてあります。手元の PC に Go や tt を入れる必要はありません。
- git、Go、GitHub CLI（gh）、Node.js、Claude Code、tt が入っています。git 以外の版は [.devcontainer/Dockerfile](.devcontainer/Dockerfile) の `ARG` で固定しています。
- コンテナの中で Docker も使えます。テスト用のデータベースなどを、手元の PC の Docker とは別に動かせます（[詳しく](#コンテナの中で-docker-を使う)）。
- Tokotachi の初期構成と、Claude Code 用のルール・スキル（`.claude/`）は、このリポジトリには入っていません。プロジェクトを作るときに、`tt` が公開元から最新のものを取得します。

## 初回の準備（PC ごとに 1 回）

Codespaces だけで使う場合、この準備は不要です。

Windows では、[ランチャー](#windows-ではランチャーの画面で操作できます)の **セットアップ確認** で、足りないものと手順を確認できます。

### 1. Docker

> **Docker Desktop のライセンスに注意**
> 従業員 250 人以上、または年間売上 1,000 万ドル超の組織での業務利用には、Docker Desktop の有償契約が必要です。最新の条件は [公式の説明](https://docs.docker.com/subscription/desktop-license/) で確認してください。ここでは Docker Desktop を使わない方法を案内します。

**Windows**

1. 管理者の PowerShell で `wsl --install -d Ubuntu-24.04` を実行し、再起動します。
2. Ubuntu を開き、[Docker Engine の公式手順](https://docs.docker.com/engine/install/ubuntu/#install-using-the-repository) に従って公式リポジトリから入れます。
3. Ubuntu で `sudo usermod -aG docker $USER` を実行します。その後 PowerShell で `wsl --shutdown` を実行し、Ubuntu を開き直します。

**macOS**（[Homebrew](https://brew.sh/ja/) が必要です）

```bash
brew install colima docker docker-buildx
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" ~/.docker/cli-plugins/docker-buildx
colima start --cpu 4 --memory 8
```

PC を再起動したあとは、`colima start` をもう一度実行します。

**Linux**

1. [Docker Engine の公式手順](https://docs.docker.com/engine/install/) に従って公式リポジトリから入れます。
2. `sudo usermod -aG docker $USER` を実行し、ログインし直します。

`docker` グループのユーザーは、そのマシンで root 相当の操作ができます。共用マシンでは管理者に確認してください。

どの OS でも、最後に次のコマンドが通ることを確認します。

```bash
docker run --rm hello-world
```

### 2. VS Code

[VS Code](https://code.visualstudio.com/) と [Dev Containers 拡張](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers) を入れます。Windows では [WSL 拡張](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-wsl) も入れます。

## 使い方

### Windows ではランチャーの画面で操作できます

[Tokotachi-Launcher.cmd](tools/windows/Tokotachi-Launcher.cmd) をダブルクリックすると、画面が開きます。必要なものはこの 1 ファイルに入っているので、ほかの人にはこのファイルだけを渡せます。**デスクトップに置く** を押すと、次からはデスクトップのアイコンで開けます。

| したいこと | 操作 |
| --- | --- |
| 足りない準備を調べる | **セットアップ確認**。VS Code、拡張機能、GitHub へのログインはボタンから進められます。WSL と Docker は手順を表示します |
| 作業を開く | プロジェクトとブランチを選び、**VS Code で開く** |
| 開発環境を最新にする | **開発環境を更新**。GitHub の `main` を取り込み、コンテナを作り直して開きます。先に、そのプロジェクトの VS Code を閉じてください |
| 使う AI を選ぶ | **VS Code で開く** の右の欄で **Claude Code** か **GitHub Copilot** を選んでおくと、VS Code の準備ができたあとにその画面を出します。それまでランチャーは閉じないでください。すでに開いている窓では切り替えません |
| すでにあるプロジェクトに参加する | 左の **追加...** → **GitHub から選ぶ**。自分のものと、招待されたもの、組織のものから選びます |
| 新しいプロジェクトを作る | 左の **追加...** → **新しく作る**。自分の GitHub アカウントに private で作ります |
| ブランチを追加する | 右の **追加...**。最新の `main` から作ります |
| ブランチを削除する | **ブランチを削除**。PC のブランチと作業フォルダを消します |
| マージ済みのブランチを片付ける | ランチャーを開いたときと **再読み込み** のときに自動で探し、まとめて消すか確認します |
| プロジェクトを PC から消す | **プロジェクトを削除**。フォルダ、全ブランチ、コンテナと、その中の Docker のデータを消します |

- プロジェクトの置き場所は Ubuntu の `~/src` です。一覧に出るのは、この PC にあるものだけです。
- ほかの人のプロジェクトに参加するには、GitHub でリポジトリに招待してもらい、届いた招待を承認しておきます。
- **開発環境を更新** では、ファイル、ブランチ、ログイン、コンテナ内の Docker のデータは残ります。`main` を取り込めないときは、コンテナを消さずに止まります。tt-starter の変更は自動では届かないので、先にプロジェクトの `main` へ取り込んでください。
- 片付けの候補になるのは、`main` への Pull Request がマージ済みで、PC のコミットがすべてそこに含まれ、コミットしていない変更がないブランチだけです。残したブランチには「マージ済み」と表示します。
- 削除しても、GitHub のリポジトリと push 済みのブランチは残ります。
- ランチャーから初めて Claude Code を出すときは、VS Code が「この URI を開くことを許可しますか?」と確認します。「今後、この拡張機能についてメッセージを表示しない」にチェックを入れて **開く** を押すと、次から出ません。
- 削除の前に、コミットや push をしていない作業の件数を表示します。残っている場合は、名前を入力しないと削除できません。`.env` など git の対象外のファイルは件数に入らず、一緒に消えます。

WSL は、名前が `Ubuntu` で始まるものを自動で選びます。ほかのものを使う場合は `-Distro <名前>` を付けて実行します。ひな形のリポジトリは、WSL の環境変数 `TT_TEMPLATE` で変えられます。

ランチャーを変更するときは、`tools/windows/open-project.ps1` か `manage-projects.sh` を直し、`tools/windows/build-launcher.sh` で 1 ファイルに作り直します。`.devcontainer/Dockerfile` を変えたときも作り直してください。

### 1. プロジェクトを作る

GitHub でこのリポジトリの **Use this template → Create a new repository** を選びます。次の手順でコンテナを開いたら、最初の 1 回だけ、コンテナ内のターミナルで Tokotachi の初期ファイルを用意します。

```bash
bash .devcontainer/setup-project.sh
git add -A
git commit -m 'chore: add Tokotachi scaffold'
git push
```

ランチャーで作った場合は済んでいるので、この操作は不要です。

すでにあるプロジェクトに参加する場合は、テンプレートから作らず、そのリポジトリを clone してください。

### 2. コンテナで開く

**VS Code の場合**

1. リポジトリを clone します。Windows では Ubuntu のターミナルを使い、Ubuntu のホーム以下（例: `~/src`）に clone します。
2. フォルダに移動し、`code .` で開きます。
3. コマンドパレットから **Dev Containers: Reopen in Container**（コンテナーで再度開く）を実行します。

Windows 側のフォルダ（`C:\...`）を直接開くと、WSL 内の Docker Engine が見つからなかったり、ファイル操作が遅くなったりします。

**Codespaces の場合**

GitHub のリポジトリ画面で **Code → Codespaces → Create codespace** を選びます。

最初の起動ではイメージを作るため数分かかります。終わると各ツールのバージョンと `tt doctor` の結果が表示されます。最後に `[OK]` と出れば準備完了です。初期ファイルを用意する前は、`tt doctor` の代わりにその手順が表示されます。

失敗があれば `[NG]` と表示されます。

### 3. 作業を始める

コンテナ内のターミナルで、リポジトリの一番上のフォルダから実行します。

```bash
tt create my-branch
cd work/my-branch
claude
```

`tt create` は、ブランチと、そのブランチ専用の作業フォルダ（git worktree）を `work/my-branch` に作ります。`main` と `master` はブランチ名に使えません。

使い終わったら、リポジトリの一番上のフォルダで `tt delete my-branch` を実行します。

- **`tt up` と `tt open <ブランチ> <機能名>` は使いません。** tt 0.10.1 で起動したコンテナの中では、コミットができません。また、同じ機能を 2 つのブランチで開くと、2 つ目も 1 つ目のブランチのコンテナになります。
- worktree の操作は、必ずコンテナ内で行ってください。worktree はコンテナ内のパスを記録するため、ホスト側の git では正しく扱えません。

### 仕様書を作りながら壁打ちする

作りたいものが固まっていなくても、Tokotachi のスキルで仕様書のたたき台を作り、直しながら決めていきます。ブランチのフォルダで開いた Claude Code に入力します。

1. ざっくりした要件を添えて、仕様書を頼みます。

   ```text
   /create-specification
   Zabbix の自動監視の仕組みを作りたい。まだ具体的には固まっていない。
   不明な点は推測で決めず、質問するか、未決事項として仕様書に書いてほしい。
   まだ実装には進まず、仕様書だけ作成してください。
   ```

2. できた仕様書（`prompts/phases/.../ideas/`）を読みます。
3. 違うところや足りないところを `/review-point` で指摘し、仕様書への反映を頼みます。納得できるまで 2 と 3 を繰り返します。
4. 承認したら `/create-implementation-plan` で実装計画を作り、同じように直します。
5. 計画を承認したら `/execute-implementation-plan` で実装します。

### GitHub Copilot を使う

Claude Code の代わりに、VS Code の GitHub Copilot も選べます。Copilot は VS Code に入っているので、拡張機能の追加は不要です。使うには、各自の GitHub アカウントで Copilot を利用できる必要があります。

1. VS Code でチャットを開き（`Ctrl+Alt+I`）、案内に従って GitHub にログインします。
2. 実行方法（ハーネス）に **Copilot** を選び、入力欄の近くでモデルを選びます。
3. `/create-specification` など、上と同じスキルを使います。一覧に出ないときは「`.claude/skills/create-specification/SKILL.md` の手順で進めて」と頼みます。

- ルールとスキルの正本は `.claude/` です。Copilot には [.github/copilot-instructions.md](.github/copilot-instructions.md) で、同じルールを読むよう案内しています。
- 会話の履歴は、Claude Code と Copilot で別々です。途中で切り替えるときは、仕様書や計画のファイルを読ませてください。
- 同じブランチで、両方に同時にファイルを編集させないでください。

### 機能を追加する

scaffold には、自分のプロジェクトの Go モジュールパスを指定します。省略すると `github.com/axsh/tokotachi/features` になります。

```bash
tt scaffold feature axsh-go-standard \
  --v feature_name=myfeature \
  --v module_path=github.com/<組織>/<リポジトリ>/features \
  --default --yes
```

## 初回だけ必要な操作

コンテナ内のターミナルで、**各自のアカウントで**ログインします。アカウントや認証情報は共有しないでください。

```bash
claude          # 画面の案内に従ってログイン
gh auth login   # GitHub.com → HTTPS → ブラウザーでログイン
```

ログイン状態は名前付きボリュームに保存されるので、コンテナを作り直しても残ります。

| ボリューム | 保存するもの |
| --- | --- |
| `tt-starter-claude` | `~/.claude`（Claude Code のログイン、設定、履歴） |
| `tt-starter-gh` | `~/.config/gh`（gh のログイン） |

- ボリュームは、同じ PC にある tt-starter 系のプロジェクトで共通です。プロジェクトごとにログインを分けたい場合は、`devcontainer.json` のボリューム名に `-${devcontainerId}` を付けます。
- 1 台の Docker を複数人で共用すると、ログイン状態も共有されてしまいます。その場合は、ボリューム名を利用者ごとに変えてください。
- ログイン状態を消すには、コンテナを削除してから `docker volume rm tt-starter-claude tt-starter-gh` を実行します。

コミットの名前とメールアドレスは、通常は VS Code がホストの設定をコンテナに引き継ぎます。未設定と言われたら `git config --global user.name` と `user.email` を設定してください。

## コンテナの中で Docker を使う

`docker` と `docker compose` を、コンテナ内のターミナルや Claude Code からそのまま使えます。手元の PC の Docker とは別に動くので、ほかのプロジェクトのコンテナは見えず、操作もされません。

- **強い防御にはなりません。** この仕組みのため、コンテナは特権（privileged）で動きます。誤操作の影響は抑えられますが、悪意のあるコードからは PC を守れません。信頼できないコードやイメージを動かさないでください。
- イメージやデータはプロジェクトごとに保存され、コンテナを作り直しても残ります。その分ディスクを使います。不要なイメージは、コンテナの中で `docker image prune -a` を実行すると消せます。
- 1 つのプロジェクトの全ブランチが、同じ Docker を共用します。2 つのブランチで同時に動かすときは、ポート番号と compose のプロジェクト名を分けてください。
- 版は `.devcontainer/devcontainer.json` の `features` で固定しています。

## 複数人で使う場合

- **同じプロジェクトは clone する。** テンプレートから作ると、履歴のつながらない別のリポジトリになります。
- **作業はブランチごとに `tt create` で分ける。** 1 つの worktree で複数の作業を混ぜません。
- **遠方知識と知識 DB は、PR の前に整理してコミットする。** worktree で `claude` を起動し、次の 2 つを実行します。

  ```text
  /systematize-far-knowledge
  /systematize-knowledge-database
  ```

  その後 `git status` を見て、`prompts/memory/`、`shared/kdb/`、`.claude/` の変更を内容を確かめてコミットします。`shared/kdb/*/data/` は手元専用で、コミット対象外です。
- **知識ファイルの衝突は MR で確認する。** 片方を機械的に選ばず、両方の内容を読んで残すものを決めます。
- **`.claude/` の生成ファイルは手で直さない。** 元になる `prompts/` 側の衝突を解消してから、`tt prompt update --target claude` で作り直します。

このドキュメントの「MR」は、GitHub の Pull Request（PR）と同じ意味です。

## tt のバージョンを上げる

1. [リリース一覧](https://github.com/axsh/tokotachi/releases) で新しい版と変更点を確認します。
2. **リポジトリの一番上のフォルダで** `git switch -c <ブランチ名>` を実行し、`.devcontainer/Dockerfile` の `ARG TT_VERSION=` を変えます（先頭の `v` は付けません）。コンテナは一番上のフォルダの設定から作られるため、`tt create` で作った `work/` の中で変えても反映されません。
3. **Dev Containers: Rebuild Container** を実行し、最後に `[OK]` と出ることを確認します。
4. `tt prompt update --target claude` を実行し、差分があれば同じ MR に含めます。
5. MR をマージしたら、一番上のフォルダを `git switch main` で戻します。全員に知らせ、**全員が** `main` を取り込んで Rebuild Container を実行します。版が混ざると、生成ファイルに余計な差分が出ます。

ツールの追加など、`.devcontainer/` のほかの変更も同じ手順で行います。

Go、Node.js、gh、Claude Code も、同じ手順で `ARG` を変えて上げます。Claude Code の自動更新は、版をそろえるために止めてあります。

## 守るルール

- **API キー、トークン、パスワードを、Dockerfile・リポジトリ・チャットに書かない。** Claude Code への指示や、Issue、MR のコメントも同じです。
- 認証は `claude` と `gh auth login` で行います。Codespaces で環境変数が必要な場合は、各自の [Codespaces secrets](https://docs.github.com/ja/codespaces/managing-your-codespaces/managing-your-account-specific-secrets-for-github-codespaces) に登録します。
- 誤って書いてしまったら、消すだけで済ませず、すぐにそのキーを無効化して発行し直します。

## ライセンス

tt-starter のファイルは [MIT License](LICENSE) です。

- 作ったプロジェクトでは、ライセンスを `.devcontainer/LICENSE` に移します。対象は tt-starter から来たファイルだけで、自分で書いたコードのライセンスは自由に決められます。
- `tt` が取得した Tokotachi のファイルと、コンテナに入る各ツールには、それぞれのライセンスや利用規約が適用されます。プロジェクトを公開する前に確認してください。
