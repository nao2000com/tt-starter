---
apiVersion: agent.meta/v1
kind: policy
id: tt-starter
uid: 4b0c7f0e-6a3d-4f6e-9d0b-2f7c1a5e8b34
title: tt-starter Project Rules
scope: project
activation:
    mode: always
applies_when: Always applies in this repository
tags:
  - baseline

---

## この場所の役割

- このリポジトリは、新しいプロジェクトの元になる製品で、全員に公開されている。同じ場所に、製品自身の仕様、計画、知識メモ、バックログも置く。
- 製品は `.devcontainer/`、`tools/`、`templates/`、`docs/` にある。`features/` にアプリを作らない。
- 作ったプロジェクトに入るのは、`.devcontainer/setup-project.sh` の一覧にあるものだけ。経緯や tt のファイルを、この一覧に加えない。
- このリポジトリの中で `.devcontainer/setup-project.sh` を実行しない。製品のファイルが外れる。試すときは、別の場所に取得した写しで行う。

## 公開リポジトリとしての決まり

コミットの前に、次のものがないか確かめる。

- 個人の名前、メールアドレス、PC のユーザー名を含むパス
- 会社名、社内の URL、IP アドレス、社内の資料の内容
- トークン、パスワード、鍵
- 関係のない非公開プロジェクトの名前や中身

利用者からの報告は「社内で使う人」のように書く。`main` への push は、すぐに利用者に届くので、毎回、持ち主の承認を取る。

## 作業の前に読むもの

関係する行の知識メモを、仕様書や変更の前に読む。

| 作業 | 読むもの |
| --- | --- |
| 何かを足す、外す | `prompts/memory/knowledge/design/` |
| ランチャー（`tools/windows/`） | `prompts/memory/knowledge/launcher/` |
| 開発コンテナ（`.devcontainer/`） | `prompts/memory/knowledge/container/` |
| 共通ルール | `prompts/memory/knowledge/common-rules/` |
| マージ後の扱い | `prompts/memory/knowledge/merged-branches/` |
| GitLab、証明書、ネットワーク | `prompts/memory/knowledge/gitlab-and-network/` |
| メニュー、Claude Code、Copilot | `prompts/memory/knowledge/menu-and-ai/` |
| 試験、公開 | `prompts/memory/knowledge/testing-and-release/` |

## バックログを変えたあと

`tt kdb-track systematize` のあとに `bash scripts/utils/list_backlog.sh` を実行し、`docs/backlog.md` を一緒にコミットする。このファイルは人が読むための写しで、直接直さない。
