---
paths:
  - "Sources/TamuCore/Preview/**"
  - "Sources/TamuCore/Files/**"
  - "Sources/TamuCode/Viewer/**"
  - "Sources/TamuCode/Workspace/**"
---

# Web プレビュー（html、markdown）

`file:` を読み込まない。独自のスキームの要求にアプリが答え、読むファイルは `PreviewAddress`（`DocumentLocation.mayRead`）だけが決める。読めるのは、開いたフォルダの中。単独で開いたファイルでは、そのファイルがあるフォルダの中（ルートとホームフォルダの直下は除く）。既定は静的表示（スクリプトなし、外部通信なし）で、緩めるのは設定（`AppSettings.previewScripts`、`previewAllowsNetwork`）とプレビューごとの許可だけ。その判定は `WebPreviewPolicy` の 1 か所に置く。許可はプレビューを表示するときに渡るので、設定が変わったら、画面に出ていない Web プレビューは捨てる（`ViewerController.previewPermissionsChanged`。保持したままにすると、前の許可のまま動き続ける）。Markdown のプレビューは、どの設定でもスクリプトを動かさない。規則に掛からない通信（WebRTC、WebTransport）は、Web ビューを作るときに切る（`closeWaysAroundTheRules`）。Mermaid の図は、別の Web ビュー（`DiagramDrawer`）で SVG にしてから、画像として渡す。スクリプト許可時に残る穴は `docs/hardening-scope.md` にある。
