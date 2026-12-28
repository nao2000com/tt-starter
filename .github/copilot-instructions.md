# Copilot 用の案内

このリポジトリのルールとスキルは、Claude Code と共通です。正本は `.claude/` にあり、ここには写しません。

- 作業を始める前に、`AGENTS.md` と `.claude/rules/project-instructions.md` を読み、従う。
- `.claude/rules/common-rules.md` があれば、必ず読む。組織の共通ルールの目次で、作業ごとに読む文書が書いてある。
- 作業に合わせて、次も読んでから始める。
  - 計画を立てる: `.claude/rules/planning-rules.md`
  - コードを書く: `.claude/rules/coding-rules.md`、`.claude/rules/logging-rules.md`
  - Python を使う: `.claude/rules/python-rules.md`
  - テストを書く・動かす: `.claude/rules/testing-rules.md`
  - 認証、秘密の値、Web の画面や API を扱う: `.claude/rules/web-security-rules.md`
  - コミットした後、push する前: `.claude/rules/far-knowledge-memory.md`
- 仕様書、実装計画、実装は `.claude/skills/` のスキルで進める。人が明示的に指示するまで、次の段階へ進まない。
- `.claude/` の生成ファイルは手で直さない。元になる `prompts/` を直して、`tt prompt update --target claude` で作り直す。
