#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
folder=$(cd "${1:?empty folder}" && pwd)
minutes="${2:-120}"
test -s lib/macosx/libanalysis.a
sources=()
for file in *.swift; do
  case "$file" in Icon.swift|Launch.swift|*Checks.swift) ;; *) sources+=("$file") ;; esac
done
export MACOSX_DEPLOYMENT_TARGET=14.0
swiftc -O -suppress-warnings -parse-as-library -import-objc-header Bridge.h "${sources[@]}" soak/Soak.swift -L lib/macosx -lanalysis -o lib/soak
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
HOME="$home" CFFIXED_USER_HOME="$home" caffeinate -i lib/soak "$folder" "$minutes" ${3:+"$3"}
