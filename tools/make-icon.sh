#!/bin/bash
# Regenerates Resources/AppIcon.icns, Resources/MenuIcon.png and docs/icon.png.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP="$(mktemp -d)"
swift tools/make-icon.swift "$TMP/icon.png" Resources/MenuIcon.png
SET="$TMP/AppIcon.iconset"
mkdir "$SET"
for s in 16 32 128 256 512; do
    sips -z $s $s "$TMP/icon.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
    sips -z $((s * 2)) $((s * 2)) "$TMP/icon.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Resources/AppIcon.icns
sips -z 256 256 "$TMP/icon.png" --out docs/icon.png >/dev/null
rm -rf "$TMP"
echo "OK: Resources/AppIcon.icns"
