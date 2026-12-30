---
paths:
  - "README.md"
  - "README.ja.md"
  - "CLAUDE.md"
  - "docs/**"
  - ".claude/rules/**"
---

# 文書

- README は英語（`README.md`）を正とし、日本語版（`README.ja.md`）を同じ内容に保つ。
- `CLAUDE.md`、`.claude/rules/`、`docs/` は日本語。
- `.claude/rules/` の規則は、`paths` で対象のファイルを絞ると、そのファイルを読み書きしたときだけ読み込まれる。`paths` の無い規則は、CLAUDE.md と同じく毎回読み込まれる。
