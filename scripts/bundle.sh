#!/bin/zsh
# Wraps the SwiftPM executable into dist/TamuCode.app (there is no Xcode project).
# Usage: scripts/bundle.sh [debug|release]   (default: release)
# Only the executable, the icon, the licenses and the titles of the item in Finder's menu go into the bundle: SwiftPM
# resources (Bundle.module) are not copied.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/toolchain.sh

CONFIG=release
for a in "$@"; do
  case "$a" in
    debug|release) CONFIG="$a" ;;
    *) echo "unknown argument: $a" >&2; exit 2 ;;
  esac
done
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/TamuCode"

APP="dist/TamuCode.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/TamuCode"
[[ "$CONFIG" == release ]] && strip -x "$APP/Contents/MacOS/TamuCode"
# The icon is the one scripts/make-icon.sh made from design/TamuCode.icon
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# The licenses, of the app and of the logos in it: their notices have to go where the logos go
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp design/logos/README.md "$APP/Contents/Resources/Logos.md"
cp design/logos/Apache-2.0.txt "$APP/Contents/Resources/Apache-2.0.txt"
# The titles of the items in Finder's menu (NSServices below). The system reads them from here, also while the app
# is not running, so they cannot be in the Swift sources with the other strings.
mkdir "$APP/Contents/Resources/"{en,ja}.lproj
cat > "$APP/Contents/Resources/en.lproj/ServicesMenu.strings" <<'STRINGS'
"Open in TamuCode" = "Open in TamuCode";
"Open in New TamuCode Window" = "Open in New TamuCode Window";
STRINGS
cat > "$APP/Contents/Resources/ja.lproj/ServicesMenu.strings" <<'STRINGS'
"Open in TamuCode" = "TamuCodeで開く";
"Open in New TamuCode Window" = "TamuCodeの別ウィンドウで開く";
STRINGS

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>TamuCode</string>
  <key>CFBundleDisplayName</key><string>Tamu Code</string>
  <key>CFBundleIdentifier</key><string>org.tamucode.TamuCode</string>
  <key>CFBundleExecutable</key><string>TamuCode</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <!-- The app's own strings are in the Swift sources. Naming the languages here makes the system's strings
       (the Window and Help menus, the standard items of the other menus) appear in them too: without it they
       are always English. Which one is used follows AppleLanguages, which the app sets from its setting. -->
  <key>CFBundleLocalizations</key><array><string>en</string><string>ja</string></array>
  <!-- What a drag of an entry of the file tree carries (NSPasteboard.PasteboardType.treeEntry) -->
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>org.tamucode.tree-entry</string>
      <key>UTTypeDescription</key><string>Tamu Code file tree entry</string>
      <key>UTTypeConformsTo</key><array><string>public.data</string></array>
    </dict>
  </array>
  <!-- The items in Finder's menu for folders. NSMessage is the method of FolderService. NSPortName is the name
       of the app's file. -->
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Open in TamuCode</string></dict>
      <key>NSMessage</key><string>openFolders</string>
      <key>NSPortName</key><string>TamuCode</string>
      <key>NSRequiredContext</key><dict><key>NSApplicationIdentifier</key><string>com.apple.finder</string></dict>
      <key>NSSendFileTypes</key><array><string>public.folder</string></array>
    </dict>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>Open in New TamuCode Window</string></dict>
      <key>NSMessage</key><string>openFoldersApart</string>
      <key>NSPortName</key><string>TamuCode</string>
      <key>NSRequiredContext</key><dict><key>NSApplicationIdentifier</key><string>com.apple.finder</string></dict>
      <key>NSSendFileTypes</key><array><string>public.folder</string></array>
    </dict>
  </array>
  <!-- For "Open With" in Finder and drops onto the Dock icon. Never the default app (Alternate) -->
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Folder</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.folder</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>Document</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.text</string><string>public.data</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP ($(du -sh "$APP" | cut -f1))"
