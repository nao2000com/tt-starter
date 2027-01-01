---
id: testing-and-release
knowledge_id: testing-and-release
title: Testing and Release（確かめ方と公開）
status: current
category_path: testing-and-release
created_at: 2027-01-01T06:42:10.536614146Z
last_updated: 2027-01-01T06:42:10.536614146Z
source_event_ids: []
---

# 確かめ方と公開の手順

## 実際の表示で確かめる

- PDF を「GitHub で見られる」と案内したが、スマホでは表示されなかった。ファイルがあることだけを確かめて、表示を見ていなかった。見た目に関わるものは、パソコンとスマホの幅の両方で見る。
- VS Code のメニューは、本物の VS Code で確かめる。ブラウザーだけでは、ファイルの監視や入力欄の不具合が見つからない。

## ランチャーの画面は、本物を開いて試せる

- `open-project.ps1` を PowerShell で読み込み（`. open-project.ps1`）、タイマーから本物のボタンを押して、出た画面の文と一覧を記録する。画面の外に置けば、使っている人の邪魔にならない。
- `manage-projects.sh` は、試験用のフォルダーとログインを使うものに差し替える。`Start-Process` も置き換え、VS Code やブラウザーを開かずに、渡した値だけを確かめる。

## 試験用のものを使う

- 利用者の実際のプロジェクトやコンテナで試さない。写しか、使い捨てのものを使い、終わったら消す。
- 共通ルールの検査を、公開中の `tt-starter` に対して動かさない。問題が見つかると、公開の課題（Issue）が作られる。

## 確かめていないことを、そう書く

- 会社の PC、本物の GitLab、Copilot のサインイン後など、手元で試せないものは、確かめていないと伝える。

## 公開の手順

1. ランチャーに入るものを変えたら、`version.txt` を上げて作り直し、`--check` を通す。メニューを変えたら、`package.json` の版も上げる。
2. ボタンや項目を変えたら、`docs/launcher.md` と `docs/menu.md` も直す。
3. push は、毎回、持ち主の承認を取る。
4. push のあと、コミット番号を指定して取得し、手元と同じか比べる。`main` の配信は 5 分ほど遅れる。
5. 1.0.0 にする時期は、持ち主が決める。
