---
id: dev-container
knowledge_id: dev-container
title: Dev Container（開発コンテナ）
status: current
category_path: container
created_at: 2027-01-01T06:42:10.455881632Z
last_updated: 2027-01-01T06:42:10.455881632Z
source_event_ids: []
---

# 開発コンテナ

## コンテナの中で Docker を使う

- アプリの開発でも Docker を使うため、コンテナの中に別の Docker を入れている（docker-in-docker）。PC 側の Docker を渡す方法だと、中の AI が PC のほかのコンテナも操作できてしまう。
- そのためコンテナは特権（privileged）で動く。**うっかりには効くが、悪意のあるプログラムを閉じ込める力はない。** 説明でもそう書く。

## ログインは、名前を固定した保存場所に置く

- `tt-starter-claude`、`tt-starter-gh`、`tt-starter-glab` を全プロジェクトで共有する。コンテナを作り直しても、プロジェクトが変わっても、ログインし直さなくてよい。
- 1 つの Docker を複数の人で使うと、ログインが混ざる。今の設計は 1 人 1 台が前提。

## 版を固定する

- tt、Go、Node.js、gh、glab、Claude Code などの版は Dockerfile に書き、配布元の照合値を確かめる。全員が同じ版を使うため、Claude Code の自動更新も止めている。

## tt doctor と改行

- 初期のコンテナには Docker がなく、`tt doctor` が必ず失敗した。起動時の確認では、想定内の失敗と本当の失敗を分けている。
- tt が取得するファイルには CRLF のものがある。git に入るときに LF になるが、作業フォルダには CRLF が残る。

## 作成済みのプロジェクトへ届ける

- ひな形の変更は、作ったあとのプロジェクトには届かない。「開発環境を更新」で、元の版、今のプロジェクト、新しい版の 3 つを比べて取り込む（0.20.0）。独自の変更は残し、ぶつかった所は名前を示して人に聞く。
- `.devcontainer/.tt-starter` に、元にした版を記録している。消すと、比べる元が推測になる。
