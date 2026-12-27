#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
bash test.sh
export IPHONEOS_DEPLOYMENT_TARGET=17.0
mkdir -p lib/iphoneos
rustc -O --crate-type staticlib --target aarch64-apple-ios analysis.rs -o lib/iphoneos/libanalysis.a
swift Icon.swift
TEAM_ID="${TEAM_ID:-}" xcodegen generate
xcodebuild -quiet -project ReverseAngle.xcodeproj -scheme Desktop -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build build
desktop="$PWD/build/Build/Products/Release/Reverse Angle.app"
codesign --verify --strict "$desktop"
"$desktop/Contents/MacOS/Reverse Angle" --verify-package
if [ -n "${TEAM_ID:-}" ]; then
  xcodebuild -quiet -project ReverseAngle.xcodeproj -scheme Tablet -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGN_IDENTITY="Apple Development" build
else
  xcodebuild -quiet -project ReverseAngle.xcodeproj -scheme Tablet -configuration Release -destination 'generic/platform=iOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
  echo "Tablet compiled unsigned. Set TEAM_ID to sign it for a device."
fi
echo BUILD_OK
