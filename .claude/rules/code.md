---
paths:
  - "Sources/**"
  - "Tests/**"
  - "scripts/**"
  - "Package.swift"
---

# コードとスクリプト

- コードコメントは英語。
- `scripts/` のスクリプトは `scripts/toolchain.sh` を読み込み、`DEVELOPER_DIR` を自分で設定する。
- バンドル ID は `org.tamucode.TamuCode`（`scripts/bundle.sh` の Info.plist）で、`AppDefaults` の保存先と同じ文字列。
- `scripts/bundle.sh` が包むのは、実行ファイル、アイコン、ライセンス（`LICENSE`、ロゴの一覧 `Logos.md`、一部のロゴの `Apache-2.0.txt`。ロゴの表示の条件を満たすため、外さない）、Finder のメニューの項目名（`ServicesMenu.strings`）だけ。SwiftPM のリソース（`Bundle.module`）は入らないので使わない。文字列は Swift のソースに置く。項目名だけは、アプリの起動前にシステムが読むので、バンドルに置く。
