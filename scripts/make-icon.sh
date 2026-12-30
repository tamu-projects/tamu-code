#!/bin/zsh
# Makes scripts/AppIcon.icns from design/TamuCode.icon. Run it after editing the icon and commit the result.
# Only this script needs Icon Composer (ictool); bundle.sh just copies the finished .icns.
# An .icns holds the default appearance only. The dark and tinted appearances need an Assets.car made by Xcode's actool.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/toolchain.sh

ICTOOL="/Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ICTOOL" ]] || ICTOOL="${DEVELOPER_DIR:h}/Applications/Icon Composer.app/Contents/Executables/ictool"
[[ -x "$ICTOOL" ]] || { echo "ictool not found: install Icon Composer" >&2; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$ICTOOL" design/TamuCode.icon --export-image --output-file "$TMP/master.png" \
  --platform macOS --rendition Default --width 512 --height 512 --scale 2 >/dev/null
swift scripts/pad-icon.swift "$TMP/master.png" "$TMP/AppIcon.iconset"
iconutil -c icns "$TMP/AppIcon.iconset" -o scripts/AppIcon.icns
echo "Wrote scripts/AppIcon.icns"
