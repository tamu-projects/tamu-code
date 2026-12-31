#!/bin/zsh
# Packs design/logos/*.svg into Sources/TamuCode/Window/LogoData.swift. Run it after changing a logo and commit both.
# The app has no resources of its own (bundle.sh copies none), so the logos go into the executable, compressed.
set -euo pipefail
cd "${0:A:h}/.."
source scripts/toolchain.sh
swift scripts/pack-logos.swift design/logos Sources/TamuCode/Window/LogoData.swift
