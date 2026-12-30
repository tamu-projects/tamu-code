# コミットメッセージ

コミットメッセージは英語と日本語の両方で書く。件名は英語で `<type>: <名詞句>`。本文は、英語のブロック（`Why:` `What:` `Impact:` `Verified:`）、空行、日本語のブロック（`理由:` `変更:` `影響:` `検証:`）の順。過去のコミットがどちらの言語の見出しを多く使っていても、常に両方を書く。

```
build: package skeleton and ported pure logic

Why: Start the rewrite from a clean repository.
What: Add the SwiftPM package with three targets
  and port the tested pure functions.
Impact: None; nothing was here before.
Verified: swift test passes (31 tests).

理由: 新しいリポジトリで作り直しを始めるため。
変更: SwiftPM パッケージを 3 ターゲットで作り、
  テスト付きの純粋関数を移植した。
影響: なし（初回コミット）。
検証: swift test が通る（31 テスト）。
```
