# CLAUDE.md

このリポジトリで作業する Claude Code 向けの指針。ディレクトリごとの約束は `.claude/rules/` にあり、該当するファイルを Read・Write・Edit したときに読み込まれる（grep や複数ファイルを読む Bash では読み込まれない）。

次のものは、先に Read する。

- `Sources/`・`Tests/`・`scripts/`・`docs/` のファイルを作るか変える前に、そのファイルか同じフォルダのファイル。
- 画面・ウィンドウ・メニュー・キー入力を計画する前に、`.claude/rules/app.md`（状態の層の約束と、引き継いだ制約）。
- 保存・文書・エディタの入力・Quick Open・検索・Git・監視・ビューアを触る前に、`docs/hardening-scope.md`（守る規則と、見送った規則）。

## プロジェクト

Tamu Code は Swift 製の macOS 用コードエディタ兼ファイルビューア。OSS（MIT）。最優先は軽さ。機能、対応形式、設定ファイルは README にある。

- 外部依存を入れない。git も同梱せず（バイナリ、libgit2、自前のリーダーのいずれも）、利用者の Mac にあるものを `GitLocator` が探して使う。`/usr/bin/git` は実行しない（App Sandbox 下で失敗し、開発ツールのない Mac ではインストールのダイアログが出る）。
- ターミナルは載せない。
- 画面の配置は決定済み：縦のアイコン列を置かず、サイドバーの上部でファイル／検索／変更の一覧／コミットグラフを切り替える。色・寸法・フォントは仮の値で、`Theme` の 1 か所に集める。

## コマンド

Xcode のツールチェーンを使う（Command Line Tools だけでは SwiftUI のマクロがコンパイルできない）。切り替えは `DEVELOPER_DIR` で行い、**`xcode-select -s` でシステムの設定を変えない。**

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift build
swift test
swift test --filter GraphLayoutTests
```

- `swift run TamuCode`：起動。後ろにフォルダとファイルを並べられる。前回のプロジェクトを戻し、渡したものを表に出す。
- `scripts/bundle.sh`：`dist/TamuCode.app` を作る（ad-hoc 署名）。既定は release で、`debug` を渡すとデバッグビルド。
- `scripts/make-icon.sh`：`design/TamuCode.icon` から `scripts/AppIcon.icns` を作る（Icon Composer が必要）。アイコンを編集したら実行してコミットする。
- `scripts/make-logos.sh`：`design/logos` の言語とツールのロゴを圧縮し、`Sources/TamuCode/Window/LogoData.swift` を作る。ロゴを足すか変えたら実行し、両方をコミットする。足してよいのは、持ち主が許可を求めていないものだけ（条件と出どころは `design/logos/README.md`）。

## 構成

`Package.swift` は macOS 27 以降、Swift 6 言語モード。ターゲットごとの一覧と約束は `.claude/rules/` の `core.md`・`app.md`・`tests.md`。

- `TamuCore`：画面に依存しない中核。AppKit と SwiftUI を import しない。
- `TamuCode`：アプリ本体（SwiftUI と AppKit）。
- `TamuCodeTests`：Swift Testing。

## 全体の約束

- ファイルを開く経路を増やさない。文書は `DocumentLocation` からしか作れず、`DocumentLocation` は `FileAccess` しか作れない（後からサンドボックスの許可を足す場所）。例外は、設定で利用者が選んだものだけ：アイコンの画像とフォルダ（`IconStore` と `IconPackReader` が読む）、Mermaid のファイル（`DiagramDrawer` が読む）。
- 文書の書き込みは `DocumentFile.save` → `FileReplacer.replace` の 1 経路だけ。ファイルツリーからの操作は `FileOperations` だけで行い、中身を書かず、既にあるものを置き換えない。
- 開いているフォルダの外にアプリが書くのは 3 つだけ：利用者のアイコンの保管庫（`IconStore`。書くのも消すのも保管庫の中に限る）、設定ファイル（`SettingsFile`。読めないファイルは上書きしない）、内蔵のアイコンの画像のキャッシュ（`IconCache`。描き直せるものだけを置く）。
- git は `GitClient` を通してだけ起動する。許可の要るリポジトリで動かさない関門（`GitPermissions`）がそこにある。
- リポジトリを書き換える git の呼び出しは、ブランチの切り替えと fetch だけ（`GitBranches`）。`--force`、変更の破棄、stash は使わない。未保存の編集がある間は切り替えない。fetch は設定で入れたときだけ行い、パスワードなどを尋ねない。
- レビューの指摘のうち、実装に入れるのは「データが消える・壊れる」ものだけ。それ以外は `docs/hardening-scope.md` に記録して見送る。
- アプリを前面に出す確認は、裏に置くつもりの起動も含めて、利用者の作業中には行わない。

## 軽量さの合格ライン

ビューアを 1 つも開いておらず、プロジェクトが 1 つの状態に当てる（2 つ以上のときは、値を記録するだけ）。大きな変更のたびに測り、`docs/measurements.md` に記録する。測り方と今の値は `.claude/rules/measurements.md`（記録の文書を開くと読み込まれる）。

- 起動：275 ms 以下（何も開かない起動と、フォルダだけを開く起動）
- メモリ（footprint）：フォルダを開いただけで 36 MB 以下、エディタでテキストを 1 つ表示して 60 MB 以下
- 実行ファイル：`strip -x` 後 3.2 MB 以下
