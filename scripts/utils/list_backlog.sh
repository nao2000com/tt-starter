#!/usr/bin/env bash
# Writes docs/backlog.md, a readable copy of the backlog corpus.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
mkdir -p docs
find shared/kdb/backlog/corpus/items -name '*.json' -exec cat {} + | jq -rs '
  def cell: gsub("\\|"; "\\|") | gsub("\n"; "<br>");
  def line($label; $text): if $text == "" then empty else "- **\($label)**: \($text | gsub("\n"; " "))" end;
  def closed: .state == "決着" or .state == "取り下げ";
  def table: "| 事項 | 種類 | 状態 | いつまでに |", "| --- | --- | --- | --- |",
    (.[] | "| [\(.title | cell)](#\(.file_name)) | \(.kind) | \(.state) | \(.due | cell) |");
  sort_by(.created_at, .kind, .file_name) |
  (map(select(closed | not))) as $open | (map(select(closed))) as $done |
  "# バックログの一覧", "",
  "まだ決めていないことと、確かめていないことです。`scripts/utils/list_backlog.sh` が作るので、直接直しません。", "",
  "## 残っているもの（\($open | length) 件）", "", ($open | table), "",
  (if ($done | length) > 0 then "## 終わったもの（\($done | length) 件）", "", ($done | table), "" else empty end),
  "## 詳しい内容",
  (($open + $done)[] | "", "<a id=\"\(.file_name)\"></a>", "", "### \(.title)", "",
    line("問題"; .problem), line("今の扱い"; .current_handling), line("選択肢"; .options),
    line("確かめること"; .questions), line("決まったらすること"; .after_decision),
    line("結論"; .decision), line("出どころ"; .origin), "- **番号**: `backlog:\(.uuid)`")
' >docs/backlog.md
