#!/bin/bash
# Packs the built Mac app for download: native/package.sh [folder]. Run build.sh first.
# A build carries the builder's folder names in its debug notes, and a permission that lets other programs
# read its memory. Both are removed and the app is signed again.
set -euo pipefail
cd "$(dirname "$0")"
built="$PWD/build/Build/Products/Release/Reverse Angle.app"
out="${1:-$PWD/build/download}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
app="$out/Reverse Angle.app"
binary="$app/Contents/MacOS/Reverse Angle"
rm -rf "$app"
ditto --norsrc --noextattr "$built" "$app"
strip -S "$binary"
cp ../LICENSE "$app/Contents/Resources/LICENSE.txt"
cp ../THIRD-PARTY-NOTICES.txt "$app/Contents/Resources/"
codesign --force --sign "${SIGN_AS:--}" --preserve-metadata=identifier "$app"
codesign --verify --strict "$app"
if grep -rlaE "/Users/|/home/" "$app"; then echo "FAILED the files above name a folder on the builder's computer" >&2; exit 1; fi
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q get-task-allow; then echo "FAILED other programs may read this app's memory" >&2; exit 1; fi
"$binary" --verify-package
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
zip="$out/Reverse-Angle-$version-mac.zip"
rm -f "$zip"
(cd "$out" && zip -qryX "$zip" "Reverse Angle.app")  # -X leaves out the builder's user and group numbers
shasum -a 256 "$zip" | sed "s#$out/##"
echo "PACKAGE_OK $zip"
