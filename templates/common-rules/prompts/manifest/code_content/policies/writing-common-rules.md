---
apiVersion: agent.meta/v1
kind: policy
id: writing-common-rules
uid: 2c7d9f04-8b1e-4d36-a5f2-90c6e13b7a58
title: "Writing the common rules"
scope: path
activation:
  mode: trigger
paths:
  - "rules/**"
---
# 共通ルールを書くとき

`rules/` のファイルを作る、直す、読む前に、一番上のフォルダーの `COMMON-RULES.md` を読み、その書き方に従う。特に `rules/tools.json`（ソフトの一覧）は独自の形なので、推測で書かない。
