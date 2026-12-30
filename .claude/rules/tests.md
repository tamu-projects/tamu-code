---
paths:
  - "Tests/**"
---

# テスト（`Tests/TamuCodeTests`）

Swift Testing。`TamuCore` は `@testable` を付けずに import する（`package` の付け忘れをビルドで検出するため）。

- 一時フォルダは `TempDir`、使い捨ての git リポジトリは `TestRepo`（利用者の git 設定を読まない）を使う。
- 警告音は `Tests/TestSilence` がテストのプロセスの中だけで止める（検索や置換のテストが、AppKit の警告音を大量に鳴らすため）。テストのターゲットにだけリンクし、アプリには入れない。
- 実際の設定（UserDefaults、Application Support の設定ファイルとアイコンの保管庫、Caches のアイコンのキャッシュ）に触れない。UserDefaults は `ScratchDefaults` のストアを注入する。設定ファイル、保管庫、キャッシュは、渡さないか、`TempDir` の中の場所を渡す（`AppSettings`・`KeyBindingStore` はファイルを渡さなければ UserDefaults に保存する。`AppContext` は 3 つとも引数に既定値が無い）。
- 非同期の順序を確かめるテストは時間で待たない。`Gate` で処理を止めておき、テストが 1 つずつ解放して完了順を決める。ファイルシステムの通知のように外から届くものだけ `settle` で待つ。実際の Web ビューでページを読み込むテスト（`WebViewerTests`）も同じ扱いで、ページの状態を `poll` で読んで待つ。どちらも期限は時刻ではなく見た回数で切る（全テストがメインアクターを共有するので、混んでいる Mac では、順番が来る前に時刻の期限が過ぎる）。これらのテストは、ネットワークに出ない住所だけを使う。
- run loop を回して待つテストは `asEvent` から始める。メインアクターで git を呼ぶテストは、終了を待つ間に run loop を回すので、`RunLoop.main.perform` を直接使うと、その中で呼ばれてタスクが進まなくなる。
- 同時に走る 2 つの処理が `Gate` に着く順は決まらない。前の処理が着いてから次を始めるか、処理ごとに別の `Gate` を使う。
- テストファイルは主題ごとに分ける（`LexerTests`、`TextEncodingTests` など）。レビューや修正の回ごとには分けない。
- `docs/hardening-scope.md` が名指しするテストは、規則を守る唯一の確かめのことがある。削ったり弱めたりする前に、その文書を読む。
- `FuzzyMatcherEquivalenceTests` を通し続け、テスト内の参照実装を簡素化しない（`FuzzyMatcher` は候補ごとにメモリを確保しない）。
