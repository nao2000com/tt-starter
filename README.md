# tt-starter

[Tokotachi（tt）](https://github.com/axsh/tokotachi) と Claude Code / GitHub Copilot を、Windows の画面操作だけで、全員が同じ環境で使えるようにするものです。

- 開発環境（git、Go、Node.js、GitHub CLI、GitLab CLI、Claude Code、tt、Docker）は、コンテナにまとめてあります。
- Tokotachi のファイルは入っていません。プロジェクトを作るときに、`tt` が公開元から最新のものを取得します。
- プロジェクトの保存先は、GitHub と、社内などに立てた GitLab から選べます。
- Windows 専用です。macOS や Linux では、[tt の公式の手順](https://github.com/axsh/tokotachi#readme) に従ってください。

個人が作った非公式のもので、Tokotachi の開発元（axsh）や、Anthropic、GitHub、GitLab とは関係ありません。

## 使い方

1. [Tokotachi-Launcher.cmd](tools/windows/Tokotachi-Launcher.cmd) をダウンロードし、ダブルクリックします。
2. 初めてのときは **セットアップ確認** を押し、足りないもの（WSL、Docker、VS Code、GitHub か GitLab へのログインなど）を案内に従ってそろえます。
3. 左の **追加...** から、プロジェクトを新しく作るか、すでにあるものを選びます。
4. 使う AI を選び、**VS Code で開く** を押します。初回は、コンテナを作るため数分かかります。
5. 初めて Claude Code を使うときは、画面の案内に従って自分のアカウントでログインします。

ほかの人には、このファイルだけを渡せます。新しい版が出ると、ランチャーの下にお知らせが出ます。

### ランチャーの操作

| したいこと | 操作 |
| --- | --- |
| 新しいプロジェクトを作る | 左の **追加...** → **GitHub に新しく作る** か **GitLab に新しく作る**。作成先は、自分のアカウントか、組織・グループから選びます。非公開（private）で作ります |
| すでにあるプロジェクトに参加する | 左の **追加...** → **GitHub から選ぶ** か **GitLab から選ぶ**。先に GitHub の招待を承認するか、GitLab でメンバーに追加してもらいます |
| ブランチを追加する | 右の **追加...**。最新の `main` から作ります |
| 使う AI を選ぶ | **VS Code で開く** の右の欄。VS Code の準備ができるまで、ランチャーは閉じないでください |
| 開発環境を最新にする | **開発環境を更新**。先に、そのプロジェクトの VS Code を閉じてください |
| ブランチを PC から消す | **ブランチを削除**。マージ済みのものは、起動時と **再読み込み** のときに自動で探して確認します |
| プロジェクトを PC から消す | **プロジェクトを削除**。フォルダ、全ブランチ、コンテナと、その中の Docker のデータを消します |

- 削除しても、GitHub や GitLab のリポジトリと push 済みのブランチは残ります。`.env` など git の対象外のファイルは、一緒に消えます。
- AI が書いた知識のメモは、整理してコミットするまで、その PC にしかありません。残っているときは、削除の前に警告します。マージ済みのブランチも、自動では片付けません。
- 初めて Claude Code を出すときは、VS Code が URI を開いてよいか確認します。「今後、この拡張機能についてメッセージを表示しない」にチェックを入れて **開く** を押すと、次から出ません。
- プロジェクトは Ubuntu の `~/src` にあります。

### GitLab を使う場合

**セットアップ確認** の「GitLab へのログイン」で、GitLab の URL とアクセストークン（権限は `api` と `write_repository`）を設定します。使える GitLab は、PC ごとに 1 つです。

- Windows に追加で入れた会社の証明書は、開発コンテナにも自動で入ります。証明書が変わったときは **開発環境を更新** を押します。
- それでも証明書のエラーになるときだけ、その GitLab に限ってエラーを無視するか選べます。通信の盗み見やなりすましに気づけなくなるので、信頼できるネットワークだけで使ってください。設定をやり直すと元に戻ります。
- 作成先に選べるのは、Maintainer 以上の権限があるグループです。Developer では、GitLab の初期設定で最初の push が拒否されるためです。
- GitHub にログインしていないと、プロジェクトを作れるのは、同じ回線の全員で合わせて 1 時間に数回までです。上限に達したら、GitHub にログインするか、時間をおいてください。
- GitLab に対応する前に作ったプロジェクトは、開発コンテナから GitLab を使えません。

## 作業の進め方

VS Code で開いた Claude Code か Copilot に、次の順で入力します。

1. `/create-specification` に、ざっくりした要件を添えて仕様書を頼みます。

   ```text
   /create-specification
   Zabbix の自動監視の仕組みを作りたい。まだ具体的には固まっていない。
   不明な点は推測で決めず、質問するか、未決事項として仕様書に書いてほしい。
   ```

2. できた仕様書を読み、`/review-point` で直します。納得できるまで繰り返します。
3. `/create-implementation-plan` で実装計画を作り、同じように直します。
4. `/execute-implementation-plan` で実装します。

- Copilot の一覧にスキルが出ないときは、「`.claude/skills/create-specification/SKILL.md` の手順で進めて」と頼みます。
- 同じブランチで、Claude Code と Copilot に同時に編集させないでください。
- `tt up` と `tt open <ブランチ> <機能名>` は使いません。tt 0.10.1 では、起動したコンテナの中でコミットができません。

## 注意

- **API キー、トークン、パスワードを、リポジトリやチャットに書かないでください。** 書いてしまったら、すぐに無効化して発行し直します。
- **開発コンテナは特権（privileged）で動きます。** 中で Docker を使うためです。悪意のあるコードからは PC を守れないので、信頼できないコードやイメージを動かさないでください。
- ログインは各自のアカウントで行います。ログイン状態は Docker のボリューム（`tt-starter-claude`、`tt-starter-gh`、`tt-starter-glab`）に残り、同じ PC のプロジェクトで共通です。GitLab のトークンも、この中に暗号化されずに保存されます。

## tt-starter を変更する人へ

- 各ツールの版は [.devcontainer/Dockerfile](.devcontainer/Dockerfile) の `ARG` と、[.devcontainer/devcontainer.json](.devcontainer/devcontainer.json) の `features` で固定しています。
- ランチャーは `tools/windows/open-project.ps1` と `manage-projects.sh` を直し、`tools/windows/build-launcher.sh` で 1 ファイルに作り直します。Dockerfile を変えたときも作り直してください。配るときは、先に `tools/windows/version.txt` の版を上げます。上げないと、お知らせが出ません。
- tt-starter の変更は、作成済みのプロジェクトには自動で届きません。
- 使う WSL は `-Distro <名前>` で、ひな形のリポジトリは WSL の環境変数 `TT_TEMPLATE` で変えられます。

## ライセンス

tt-starter のファイルは [MIT License](LICENSE) です。作ったプロジェクトでは `.devcontainer/LICENSE` に移し、自分で書いたコードには適用しません。

`tt` が取得した Tokotachi のファイルと、コンテナに入る各ツールには、それぞれのライセンスや利用規約が適用されます。プロジェクトを公開する前に確認してください。
