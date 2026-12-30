# Sourced by the other scripts: points DEVELOPER_DIR at Xcode's toolchain.
# The package needs Xcode (the Command Line Tools alone cannot compile SwiftUI macros such as @State).
# The system-wide `xcode-select` setting is left as it is. Set DEVELOPER_DIR yourself to pick a specific Xcode.
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
  [[ "$DEVELOPER_DIR" == *.app/Contents/Developer ]] || DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
[[ -d "$DEVELOPER_DIR" ]] || { echo "Xcode not found at $DEVELOPER_DIR: install Xcode or set DEVELOPER_DIR" >&2; exit 1; }
export DEVELOPER_DIR
