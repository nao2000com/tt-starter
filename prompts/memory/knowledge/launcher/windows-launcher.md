---
id: windows-launcher
knowledge_id: windows-launcher
title: Windows Launcher（ランチャー）
status: current
category_path: launcher
created_at: 2027-01-01T06:42:10.439688192Z
last_updated: 2027-01-01T06:42:10.439688192Z
source_event_ids: []
---

# Windows のランチャー

## 1 つのファイルで配る

- 元は `tools/windows/` の複数のファイル。`build-launcher.sh` で `Tokotachi-Launcher.cmd` にまとめる。元のファイルか Dockerfile を直したら、必ず作り直し、`--check` で確かめる。
- 中身を変えたら `version.txt` を上げる。利用者への「新しい版」のお知らせは、この番号で判断する。

## 文字と改行の決まり

- `.cmd` は CRLF のまま git に入れる（`*.cmd -text`）。LF で保存すると、GitHub から直接ダウンロードしたファイルが動かない。
- `open-project.ps1` は BOM 付きの UTF-8 にする。BOM がないと、Windows PowerShell 5.1 で日本語が壊れる。

## 黒い画面を残さない

- Windows Terminal は、PowerShell の `-WindowStyle Hidden` を無視する。`conhost.exe` から起動すると、一瞬出るだけになる（0.19.0）。

## 利用者の Ubuntu は古いことがある

- Ubuntu 20.04 の git には `git init -b` がない。WSL 側で使うのは基本的なコマンドだけにし、新しい git、gh、tt が要る処理は道具のコンテナの中で動かす。

## 途中で失敗しても、何も残さない

- 新しいプロジェクトは一時フォルダで全部用意してから、GitHub や GitLab にリポジトリを作る。先に作ると、失敗したときに空のリポジトリが残る。

## 消す前に、ここにしかないものを数える

- コミットしていない変更、push していないコミット、整理前の知識メモ、書き出していないバックログを数えて見せる。
- GitHub 側で消えたブランチは push 済みと数えない。数え間違えて、警告が出ない不具合があった（0.15.1 で修正）。
- 調べられなかったときは 0 件と扱わず、止める。
