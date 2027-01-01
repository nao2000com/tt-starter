# 経緯と開発

tt-starter を**どう考えて作ったか**と、開発のしかたです。使うだけの方は、読まなくてかまいません。

変更を提案したい方は、先に [変更を提案する前に](../CONTRIBUTING.md) を読んでください。

## 何がどこにあるか

| 知りたいこと | 場所 |
| --- | --- |
| まだ決めていないこと、確かめていないこと | [バックログの一覧](backlog.md) |
| これまでの流れ | [版ごとの経緯](history.md) |
| 機能の仕様と計画 | [仕様書](../prompts/phases/000-foundation/branches/main/ideas) |

決めた理由と、失敗から学んだことは、知識メモにあります。

| テーマ | 主な内容 |
| --- | --- |
| [全体の設計](../prompts/memory/knowledge/design/design-decisions.md) | ひな形に入れるものと入れないもの |
| [ランチャー](../prompts/memory/knowledge/launcher/windows-launcher.md) | 配り方、文字と改行、消す前の確認 |
| [開発コンテナ](../prompts/memory/knowledge/container/dev-container.md) | 特権が必要な理由、ログインの保存場所 |
| [共通ルール](../prompts/memory/knowledge/common-rules/common-rules.md) | 取り込む前の検査、作らないと決めたこと |
| [マージしたあと](../prompts/memory/knowledge/merged-branches/merged-branches.md) | 作業を止める仕組み、メモの引き継ぎ |
| [GitLab と会社のネットワーク](../prompts/memory/knowledge/gitlab-and-network/gitlab-and-company-network.md) | 証明書、権限、回数制限 |
| [メニューと AI](../prompts/memory/knowledge/menu-and-ai/menu-and-ai-ai.md) | Claude Code と Copilot への渡し方、自動承認 |
| [確かめ方と公開](../prompts/memory/knowledge/testing-and-release/testing-and-release.md) | 試験のしかた、公開の手順 |

2027-01-01 より前の内容は、コミットの説明と開発中の記録から、AI が後でまとめ直したものです。

## 開発のしかた

tt-starter 自身も、[Tokotachi（tt）](https://github.com/axsh/tokotachi) の進め方で開発します。

1. ランチャーの **追加...** → **GitHub から選ぶ** で tt-starter を追加します。一覧に出るのは、書き込みの権限がある人だけです。ほかの方は、fork を自分のアカウントに作ると選べます。
2. ブランチを作り、VS Code で開きます。
3. Tokotachi メニューから、仕様書、計画、実装の順に進めます。

- このリポジトリの中で `.devcontainer/setup-project.sh` を実行しないでください。新しいプロジェクト用の処理で、製品のファイルが外れます。
- ランチャーの画面は Windows でしか確かめられません。開発コンテナの中でできるのは、編集と一部の検査までです。
- `main` に入った変更は、次に作られるプロジェクトからすぐに使われます。

## ライセンス

| 対象 | ライセンス |
| --- | --- |
| 下の行以外（`.devcontainer/`、`tools/`、`templates/`、`docs/`、知識メモ、仕様書、バックログなど） | [MIT License](../LICENSE) |
| Tokotachi から取得したファイル（`.claude/rules/` と `.claude/skills/`、`.kotoshiro/`、`AGENTS.md`、`features/README.md`、`prompts/manifest/`、`prompts/memory/schemas/`、`prompts/phases/README.md`、`scripts/`、`shared/README.md`、`shared/libs/`） | [GPL-3.0](../LICENSE-tokotachi)。著作権は [Tokotachi](https://github.com/axsh/tokotachi) の作者にあります |

`scripts/utils/list_backlog.sh` と `tt-starter.md`（AI 向けの決まり）は、tt-starter で作ったものです。
