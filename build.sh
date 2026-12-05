#!/bin/bash
# Builds Vigie (arm64) and assembles build/Vigie.app, Sparkle and translations included.
# Signing: IDENTITE="Certificate name" ./build.sh, else the name written in the local
# .identite file, else an ad hoc signature.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64

APP="build/Vigie.app"
SPARKLE=".build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$(swift build -c release --arch arm64 --show-bin-path)/Vigie" "$APP/Contents/MacOS/Vigie"
strip -x "$APP/Contents/MacOS/Vigie"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/AppIcon.icns Resources/*.png "$APP/Contents/Resources/"
cp -R "$SPARKLE" "$APP/Contents/Frameworks/"
# Apple Silicon only: drop the Intel half of the embedded framework.
find "$APP/Contents/Frameworks" -type f -perm +111 | while read -r f; do
    if lipo -archs "$f" 2>/dev/null | grep -q x86_64; then lipo "$f" -thin arm64 -output "$f"; fi
done

[ -z "${IDENTITE:-}" ] && [ -f .identite ] && IDENTITE="$(head -1 .identite)"
IDENTITE="${IDENTITE:--}"
# Sparkle is signed from the inside out, then the app.
FW="$APP/Contents/Frameworks/Sparkle.framework"
for piece in Versions/B/XPCServices/Installer.xpc Versions/B/XPCServices/Downloader.xpc \
             Versions/B/Autoupdate Versions/B/Updater.app; do
    codesign --force --sign "$IDENTITE" "$FW/$piece"
done
codesign --force --sign "$IDENTITE" "$FW"
codesign --force --sign "$IDENTITE" "$APP"

echo "OK: $APP"
