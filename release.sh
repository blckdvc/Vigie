#!/bin/bash
# Publishes a version: ./release.sh 0.2.0
# Builds, zips the app, signs the archive (Sparkle key from the keychain), generates
# appcast.xml and creates the GitHub Release. Installed copies then find it by themselves.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:?usage: ./release.sh <version>}"
REPO="blckdvc/Vigie"
TOOLS=".build/artifacts/sparkle/Sparkle/bin"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" Resources/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" Resources/Info.plist
./build.sh

rm -rf dist && mkdir dist
ditto -c -k --sequesterRsrc --keepParent build/Vigie.app "dist/Vigie-$VERSION.zip"
"$TOOLS/generate_appcast" dist \
    --download-url-prefix "https://github.com/$REPO/releases/download/v$VERSION/"

git diff --quiet || git commit -am "Release $VERSION"
git tag "v$VERSION"
git push origin HEAD "v$VERSION"
gh release create "v$VERSION" "dist/Vigie-$VERSION.zip" dist/appcast.xml \
    --repo "$REPO" --title "Vigie $VERSION" --generate-notes
