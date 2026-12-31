---
paths:
  - "Sources/TamuCore/**"
---

# TamuCore（`Sources/TamuCore`）

画面に依存しない中核。AppKit と SwiftUI を import しない（使うのは Foundation と、その下のシステムライブラリ。今は CommonCrypto、CoreServices、simd）。他のターゲットに見せる宣言には `package` を付ける。

一覧はすべてではない。載っていないフォルダや型は、その宣言に付いたコメントを読む。

- `Files/`：`FileOperations`（ファイルツリーからの作成・名前の変更・移動・ゴミ箱への移動。ディスクを変える操作はここだけ。置き換えず、消さず、リンクを解決しない）、`FileAccess`（`DocumentLocation` を発行する。`DocumentLocation.mayRead` が、ビューアが文書の代わりに読んでよい関連ファイルを決める。開いたフォルダの中か、単独で開いたファイルならそのファイルがあるフォルダの中）、`FilePath`（実パス、パスがフォルダの中かどうかの比較など）、`ViewerKind`（拡張子からビューアの種類を引く表。ビュー自体はアプリ側の `Viewer/`）
- `Icons/`：`IconCache`（内蔵と利用者のアイコンを描いた画像のキャッシュ。Caches の中で、消えてもよいものだけを置く。規則は `docs/hardening-scope.md` の「内蔵のアイコンのキャッシュ」）と、利用者のアイコン。`IconStore`（保管庫。利用者が選んだ画像のコピーと索引。ブロックするのでメインスレッドの外から呼ぶ）、`IconPackReader`（アイコン一式のフォルダの解釈。VS Code のアイコンテーマか、対象の名前を付けた画像のフォルダ。選んだフォルダの外の画像は取り込まない）、`IconIndex`（どの名前にどの画像を出すか。引き方は VS Code のテーマと同じ）。規則は `docs/hardening-scope.md` の「利用者のアイコン」
- `Git/`：`GitClient`（git の実行。ブロックするのでメインスレッドの外から呼ぶ）、`GitLocator`（git の実体の探索。守りに要る機能の無い、2.45.1 より古い git は使わない）、`GitPermissions`（そのリポジトリで git を動かしてよいか。リポジトリの設定は git に実行させるコマンドを書けるので、害の無いと分かっている設定だけのときか、利用者が許可したときだけ動かす。見るのは、git を起動するただ 1 か所の `GitClient.process`。規則は `docs/hardening-scope.md` の「Git と監視」）、`GitDiff`（インデックス版との差分マーカー）、`GitChanges`（未コミットの変更とコミットで変わったファイルの一覧、1 ファイルの差分の取得。リポジトリの最上位で、インデックスを書き換えずに実行する。git が無視するパスの一覧もここで、これだけは開いているフォルダで実行する。変更の一覧からファイルツリーの印を作る `ChangedFile.marks` も同じファイル）と `UnifiedDiff`（差分の出力を行に分ける）、`GitBranches`（ブランチの一覧、切り替え、fetch）と `Blame`（ファイルの各行を最後に変更したコミット。同じファイル）、`Commit`（付いている名前の分解と、コミットを含むブランチの計算もここ）、`GraphLayout`（コミットグラフのレーン割り当て）、`RecordSplitter`（届いた順のバイト列をレコードに切り出す）
- `Search/`：`FileIndex`（ファイルの列挙。リポジトリでは `git ls-files`、それ以外は走査）、`FileListState`（Quick Open の一覧の持ち方）、`PaletteState`（パレットに出ている候補と、それを実行してよいかの判定）、`FuzzyMatcher`、`ProjectSearch`（全ファイルをエディタと同じデコードで照合する。並列）
  - `FuzzyMatcher` は候補ごとにメモリを確保しない。`FuzzyMatcherEquivalenceTests` を通し続け、テスト内の参照実装を簡素化しない。
- `Syntax/`：`Lexer` と `Language`（色分け。言語を足すときは `Language.all` に 1 件足す。タグのある言語（HTML、PHP、Vue など）は `Language.Markup` に、埋め込む言語とその印を書く。JSX は JavaScript の側で読む）、`WebServer`（nginx と Apache の設定を、名前か入っているフォルダで見分ける。`Language` と同じファイル。アイコンも同じ判定を使う）、`CommentMarks`（⌘/ で使うコメントの印と、付け外しした結果。`Language.commentMarks` が、付けた結果を読み直して、本当にコメントになるときだけ印を返す。場合分けを足す前に読む規則は `docs/hardening-scope.md` の「コメントの切り替え」）、`Indentation`（インデントの単位、ガイド線の本数、折り返した行の字下げ）、`FoldRegions`（本文のどこを畳めるか。インデントと Markdown の見出しで決める）と `Folds`（今畳んである範囲。編集に合わせて動かし、編集が及んだ範囲は開く。同じファイル `Folding`）
- `Session/`：`Session`（プロジェクト 1 つ分）、`ProjectSessions`（ウィンドウ 1 つ分。その並びと、表に出ているもの。最後に使ったウィンドウの記録の `others` に、ほかのウィンドウが使った順に入る）、`SessionStore`、`SettingsFile`（設定の JSON ファイル。渡されたキーだけを変えてほかを残す）、`AppDefaults`（セッションなど、ファイルに置かないものの保存先。バンドルの外で起動しても `org.tamucode.TamuCode` に書く）
- `Preview/`：`PreviewContent`（テキストのプレビューの中身。svg・csv・html・markdown の本文から作る）、`CSVTable`（csv を行とセルにする。行と列に上限があり、切り詰めたことを返す）、`MarkdownHTML`（Foundation のパーサで Markdown を HTML にする。文書内の HTML はエスケープする）、`DiagramPage`（その HTML から Mermaid のコードを取り出し、描けた図を画像として差し込む）、`PreviewAddress`（Web プレビューの住所と、その要求が読んでよいファイルの判定）、`WebPreviewPolicy`（Web プレビューがしてよいこと。スクリプト、外部通信、ナビゲーションの判定と、通信を止める規則）、`OrbitCamera`（3D のビューアのカメラの計算。止まらない回転、平行移動、拡大縮小。描画エンジンを知らない）
- `Commands/`：`CommandID`（全コマンドの一覧。ショートカットとコマンドパレットはここから作る。メニューはアプリ側の `AppCommands` に手で並べる）
- `Localization/`：`AppLanguage`、`L10nKey`、`L10n`（実行中に言語を切り替えるための独自の表。コマンドの表示名は `L10n.commandTitles`）
