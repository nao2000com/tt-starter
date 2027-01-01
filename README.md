# tt-starter

[Tokotachi（tt）](https://github.com/axsh/tokotachi) と Claude Code / GitHub Copilot を、Windows の画面操作だけで、全員が同じ環境で使えるようにするものです。

- 開発環境（git、Go、Node.js、GitHub CLI、GitLab CLI、Claude Code、GitHub Copilot CLI、tt、Docker）は、コンテナにまとめてあります。Python、Terraform など、チームで変わるソフトは [共通ルール](#共通ルール任意) で足せます。
- プロジェクトを作るときに、`tt` が Tokotachi のファイルの最新のものを公開元から取得します。tt-starter 自身の経緯や仕様書は、作ったプロジェクトには入りません。
- プロジェクトの保存先は、GitHub と、社内などに立てた GitLab から選べます。
- 作った背景と、できることの紹介: [スライド（15 枚）](https://github.com/nao2000com/tt-starter/blob/main/docs/introduction.md)
- 決めた理由、検討中のこと、変更の提案のしかた: [経緯と開発](https://github.com/nao2000com/tt-starter/blob/main/docs/development.md)
- Windows 専用です。macOS や Linux では、[tt の公式の手順](https://github.com/axsh/tokotachi#readme) に従ってください。

個人が作った非公式のもので、Tokotachi の開発元（axsh）や、Anthropic、GitHub、GitLab とは関係ありません。

## 使い方

1. [Tokotachi-Launcher.cmd](tools/windows/Tokotachi-Launcher.cmd) をダウンロードし、ダブルクリックします。
2. 初めてのときは **セットアップ確認** を押し、足りないもの（WSL、Docker、VS Code、GitHub か GitLab へのログインなど）を案内に従ってそろえます。
3. 左の **追加...** から、プロジェクトを新しく作るか、すでにあるものを選びます。
4. **VS Code で開く** を押します。初回は、コンテナを作るため数分かかります。
5. VS Code の左に出る **Tokotachi メニュー** で、使う AI とやることを選びます。初めて AI を使うときは、画面の案内に従って自分のアカウントでログインします。

ほかの人には、このファイルだけを渡せます。新しい版が出ると、ランチャーの下にお知らせが出ます。

### ランチャーの操作

全部のボタンの説明と、場面ごとの進め方は、[ランチャーの使い方](https://github.com/nao2000com/tt-starter/blob/main/docs/launcher.md) にあります。

| したいこと | 操作 |
| --- | --- |
| 新しいプロジェクトを作る | 左の **追加...** → **GitHub に新しく作る** か **GitLab に新しく作る**。作成先は、自分のアカウントか、組織・グループから選びます。非公開（private）で作ります |
| すでにあるプロジェクトに参加する | 左の **追加...** → **GitHub から選ぶ** か **GitLab から選ぶ**。先に GitHub の招待を承認するか、GitLab でメンバーに追加してもらいます |
| ブランチを追加する | 右の **追加...**。最新の `main` から作ります |
| 開発環境を最新にする | **開発環境を更新**。先に、そのプロジェクトの VS Code を閉じてください |
| AI からの確認を減らす | **自動承認** をオンにして、**VS Code で開く** を押します（[説明と注意](https://github.com/nao2000com/tt-starter/blob/main/docs/launcher.md#自動承認中央のチェック)） |
| 会社やチームの共通ルールを使う | 新しく作るときに選ぶか、あとから **適用する...** で加えます（[説明](#共通ルール任意)） |
| ブランチを PC から消す | **ブランチを削除**。マージ済みのものは、起動時、VS Code から戻ったとき、**再読み込み** のときに自動で探して確認します |
| プロジェクトを PC から消す | **プロジェクトを削除**。フォルダ、全ブランチ、コンテナと、その中の Docker のデータを消します |

- 削除しても、GitHub や GitLab のリポジトリと push 済みのブランチは残ります。`.env` など git の対象外のファイルは、一緒に消えます。
- **`main` にマージしたブランチでは、作業を続けられません。** VS Code がお知らせを出し、Claude Code と GitHub Copilot への依頼も止めます。次の作業は、新しいブランチで始めます（[説明](https://github.com/nao2000com/tt-starter/blob/main/docs/menu.md#マージしたあと)）。
- AI が書いた知識のメモは、整理してコミットするまで、その PC にしかありません。残っているときは、削除の前に警告します。マージ済みのブランチも、自動では片付けません。
- 会社のネットワークでつながらない、証明書のエラーが出るときは、**セットアップ確認** のボタンで直せます（[説明](https://github.com/nao2000com/tt-starter/blob/main/docs/launcher.md#会社のネットワークで使うとき)）。
- プロジェクトは Ubuntu の `~/src` にあります。

### GitLab を使う場合

**セットアップ確認** の「GitLab へのログイン」で、GitLab の URL とアクセストークン（権限は `api` と `write_repository`）を設定します。使える GitLab は、PC ごとに 1 つです。

- Windows に追加で入れた会社の証明書は、開発コンテナにも自動で入ります。証明書が変わったときは **開発環境を更新** を押します。
- それでも証明書のエラーになるときだけ、その GitLab に限ってエラーを無視するか選べます。通信の盗み見やなりすましに気づけなくなるので、信頼できるネットワークだけで使ってください。設定をやり直すと元に戻ります。
- 作成先に選べるのは、Maintainer 以上の権限があるグループです。Developer では、GitLab の初期設定で最初の push が拒否されるためです。
- GitHub にログインしていないと、プロジェクトを作れるのは、同じ回線の全員で合わせて 1 時間に数回までです。上限に達したら、GitHub にログインするか、時間をおいてください。
- GitLab に対応する前に作ったプロジェクトは、開発コンテナから GitLab を使えません。

### 共通ルール（任意）

「基盤は Azure」「秘密の値は Key Vault」のような組織の決まりを 1 か所にまとめ、各プロジェクトの AI に守らせることができます。AI は目次を毎回読み、詳しい文書は、関係する作業のときだけ読みます。開発コンテナに入れるソフト（Python、Terraform など）も、名前と版の一覧でそろえられます。

**ルールを用意する人**

1. **追加...** → 新しく作る画面の「共通ルール」で **共通ルールを書くプロジェクトとして作る** を選びます。
2. Tokotachi メニューの **ルールを相談しながら書く、直す** で書き、**配る前に検査する** で確かめて、`main` に取り込みます。
3. `main` を保護し、変更できる人を絞ります。GitHub の無料プランでは、非公開リポジトリの `main` を保護できません。書き方と設定は、できたフォルダーの `COMMON-RULES.md` にあります。

**ルールを使う人**

- 新しく作るときは、同じ画面で共通ルールのリポジトリを選びます。読む権限があり、同じサービス（GitHub か GitLab）にあるものだけが出ます。
- ランチャーでは、プロジェクトが使っている共通ルールごとにまとまって出ます。作成済みのプロジェクトにも **適用する...** で加えられ、**外す...** でやめられます。
- 新しい版があると **更新する...** が出ます。調べるのは起動時と **再読み込み** のときで、自動では入れません。
- どの変更も専用のブランチに入ります。`main` への取り込みを依頼し、取り込まれると反映されます。ソフトは、そのあとで **開発環境を更新** を押すと入ります。
- ソフトの一覧がある共通ルールを使うには、ランチャーの 0.20.0 以降が必要です。古いランチャーでは検査で止まります。先に全員のランチャーを新しくしてください。

**取り込む前の検査**

- 取り込む前に、決まった項目の検査と、AI による検査をして、最後に人が内容を確かめます。検査した版だけを取り込めます。
- **ルールの文章は、検査のために AI に送られます。** 使う AI は、ログイン中の Claude Code です。ログインしていなければ、GitHub Copilot を使います。
- 問題が見つかると取り込まず、共通ルールのリポジトリに、あなたの名前で課題（Issue）を作って管理者に知らせます。作れないときは、送る文章を表示します。
- ソフトは、Ubuntu の公式パッケージと Dev Containers の公式の追加機能だけを使えます。名前と版があるかは調べますが、ソフトの中身が安全かどうかまでは調べません。
- 検査には見落としもあり、AI がルールに従わないこともあります。破ると困るものは、CI/CD やクラウドの設定でも止めてください。

## 作業の進め方

全部の項目の説明と、進め方の例は、[Tokotachi メニューの使い方](https://github.com/nao2000com/tt-starter/blob/main/docs/menu.md) にあります。

VS Code の左の **Tokotachi メニュー**（チェックリストのアイコン）で **やること** を選び、内容を書いて **今の会話に入れる** か **新しい会話に入れる** を押します（Copilot は **AI の入力欄に入れる**）。文章を確かめてから、自分で送信します。

1. **要件をまとめて仕様書を作る**: ざっくりした要件で始められます。
2. **仕様書や計画を直す**: できた仕様書を読み、納得できるまで繰り返します。
3. **実装計画を作る**: できた計画も、同じように直します。
4. **計画どおりに実装する**: コミットと push まで行います。
5. **main への取り込みを依頼する**: プルリクエスト（GitLab ではマージリクエスト）を作ります。

- 迷ったら **次に何をすればよいか聞く** を選びます。調査、テスト、知識の記録などもメニューにあります。
- 同じブランチで、Claude Code と Copilot に同時に編集させないでください。
- `tt up` と `tt open <ブランチ> <機能名>` は使いません。tt 0.10.1 では、起動したコンテナの中でコミットができません。

## 注意

- **API キー、トークン、パスワードを、リポジトリやチャットに書かないでください。** 書いてしまったら、すぐに無効化して発行し直します。
- **開発コンテナは特権（privileged）で動きます。** 中で Docker を使うためです。悪意のあるコードからは PC を守れないので、信頼できないコードやイメージを動かさないでください。
- ログインは各自のアカウントで行います。ログイン状態は Docker のボリューム（`tt-starter-claude`、`tt-starter-gh`、`tt-starter-glab`）に残り、同じ PC のプロジェクトで共通です。GitLab のトークンも、この中に暗号化されずに保存されます。

## tt-starter を変更する人へ

- 先に [経緯と開発](https://github.com/nao2000com/tt-starter/blob/main/docs/development.md) を読んでください。決めた理由と、まだ決めていないことがあります。
- 作ったプロジェクトに入れるファイルは、`.devcontainer/setup-project.sh` に書いたものだけです。新しく配るものを足したら、そこにも書いてください。
- ランチャーのボタンやメニューの項目を変えたら、`docs/launcher.md` と `docs/menu.md` も直してください。
- 各ツールの版は [.devcontainer/Dockerfile](.devcontainer/Dockerfile) の `ARG` と、[.devcontainer/devcontainer.json](.devcontainer/devcontainer.json) の `features` で固定しています。
- ランチャーは `tools/windows/open-project.ps1` と `manage-projects.sh` を直し、`tools/windows/build-launcher.sh` で 1 ファイルに作り直します。Dockerfile を変えたときも作り直してください。配るときは、先に `tools/windows/version.txt` の版を上げます。上げないと、お知らせが出ません。
- Tokotachi メニューは、VS Code の拡張機能です。項目と文面は [.devcontainer/tokotachi-menu/menu.json](.devcontainer/tokotachi-menu/menu.json) で直します。コンテナを作るときに組み込むので、直したら **開発環境を更新** を押します。
- 共通ルールの検査は `tools/common-rules/`、ひな形は `templates/common-rules/` にあります。検査もランチャーに組み込むので、直したら作り直してください。
- チームで変わるもの（ルール、ソフト）は、tt-starter ではなく共通ルールに書きます。
- tt-starter の変更は、作成済みのプロジェクトには自動で届きません。**開発環境を更新** を押したときに、取り込むかを聞きます。届くのは `.devcontainer/`、`.gitignore`、`.gitattributes`、`.github/copilot-instructions.md`、`.claude/settings.json` と、共通ルールを書くプロジェクトの `tools/common-rules/`、`COMMON-RULES.md` などです。処理は `tools/windows/update-environment.js` にあります。
- 使う WSL は `-Distro <名前>` で、ひな形のリポジトリは WSL の環境変数 `TT_TEMPLATE` で変えられます。

## ライセンス

tt-starter が作ったファイルは [MIT License](https://github.com/nao2000com/tt-starter/blob/main/LICENSE) です。作ったプロジェクトでは `.devcontainer/LICENSE` に移し、自分で書いたコードには適用しません。

tt-starter 自身の開発に使う Tokotachi のファイルは [GPL-3.0](https://github.com/nao2000com/tt-starter/blob/main/LICENSE-tokotachi) で、著作権は [Tokotachi](https://github.com/axsh/tokotachi) の作者にあります。対象は [経緯と開発](https://github.com/nao2000com/tt-starter/blob/main/docs/development.md#ライセンス) に書いています。

`tt` が取得した Tokotachi のファイルと、コンテナに入る各ツールには、それぞれのライセンスや利用規約が適用されます。プロジェクトを公開する前に確認してください。
