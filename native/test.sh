#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
here=$PWD
clip="${1:-$here/rehearsal.mp4}"
test -s "$clip"
export MACOSX_DEPLOYMENT_TARGET=14.0
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
mkdir -p lib/macosx "$scratch/log"
rustc -O --test analysis.rs -o lib/test-analysis
lib/test-analysis
rustc -O --crate-type staticlib --target aarch64-apple-darwin analysis.rs -o lib/macosx/libanalysis.a

views=(App.swift ReviewView.swift Operator.swift Studio.swift StudioView.swift StudioTimeline.swift StudioCompare.swift StudioOversight.swift StudioNotes.swift StudioScenes.swift MarkerExportView.swift PairingView.swift ObservationView.swift TransportView.swift PlacementView.swift RevealView.swift StudioFirstUse.swift StudioNaming.swift StudioBasis.swift StudioReport.swift StudioImports.swift)
sources=()
for file in *.swift; do
  case "$file" in Icon.swift|Launch.swift|*Checks.swift) continue ;; esac
  case " ${views[*]} " in *" $file "*) continue ;; esac
  sources+=("$file")
done
harnesses=(${REVERSE_ONLY:-*Checks.swift})
lower() { echo "${1%.swift}" | tr '[:upper:]' '[:lower:]'; }

compile() {
  local harness=$1 name files
  name=$(lower "$harness")
  files=("${sources[@]}")
  case "$name" in operatorchecks|screenchecks|storagechecks|safetychecks|markerchecks|firstusechecks|studiochecks|basischecks|reportchecks|importchecks|headchecks) files+=("${views[@]}") ;; esac
  swiftc -parse-as-library -import-objc-header Bridge.h "${files[@]}" "$harness" -L lib/macosx -lanalysis -o "lib/$name"
}
isolated() {
  local home="$scratch/home-$1"
  shift
  mkdir -p "$home"
  # A stuck check is stopped after 10 minutes and shows where it stood, instead of holding up the rest.
  (cd "$home" && HOME="$home" CFFIXED_USER_HOME="$home" perl -e '
    my $check = fork // die $!;
    if (!$check) { exec @ARGV or die $! }
    $SIG{ALRM} = sub { print "STUCK\n"; system "sample", $check, "1", "-mayDie"; kill 9, $check };
    alarm 600;
    1 while waitpid($check, 0) < 0;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@")
}
check() {
  local name=$1 folder="$scratch/$1"
  mkdir "$folder"
  case "$name" in
    checks)
      isolated "$name" "$here/lib/checks"
      isolated "$name" "$here/lib/checks" --long
      if [ -n "${REVERSE_FACE_FIXTURE:-}" ]; then isolated "$name" "$here/lib/checks" "$REVERSE_FACE_FIXTURE"; fi ;;
    flowchecks) isolated "$name" "$here/lib/$name" "$clip" ;;
    relinkchecks) isolated "$name" "$here/lib/$name" "$clip" "$folder" ;;
    screenchecks) isolated "$name" "$here/lib/$name" "${REVERSE_SHOTS:-$folder}" ;;
    *) isolated "$name" "$here/lib/$name" "$folder" ;;
  esac
}
settle() {
  local failed=0 i
  for i in "${!jobs[@]}"; do
    if ! wait "${jobs[$i]}"; then
      echo "FAILED ${labels[$i]}"
      failed=1
      cat "$scratch/log/${labels[$i]}"
    elif [[ ${labels[$i]} != compile-* ]]; then
      cat "$scratch/log/${labels[$i]}"
    fi
  done
  jobs=()
  labels=()
  return $failed
}
# Checks carry time limits, so only as many run at once as the machine can hold.
width=$(( $(sysctl -n hw.ncpu) / 2 + 1 ))
start() {
  local label=$1
  shift
  while [ "$(jobs -rp | wc -l)" -ge "$width" ]; do sleep 0.2; done
  "$@" >"$scratch/log/$label" 2>&1 &
  jobs+=($!)
  labels+=("$label")
}

unlisted=0
for file in *.swift; do
  case "$file" in Icon.swift|*Checks.swift) continue ;; esac
  grep -q "path: $file\$" project.yml || { echo "FAILED $file is in no app target; add it to project.yml"; unlisted=1; }
done
[ "$unlisted" = 0 ]
tablet() {
  local files
  files=($(sed -n '/^targetTemplates:/,/^targets:/s/.*path: \(.*\.swift\)$/\1/p' project.yml))
  swiftc -typecheck -parse-as-library -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios17.0 -import-objc-header Bridge.h "${files[@]}"
}

jobs=()
labels=()
if [ -z "${REVERSE_ONLY:-}" ]; then start compile-ipad-app tablet; fi
for harness in "${harnesses[@]}"; do start "compile-$(lower "$harness")" compile "$harness"; done
settle

# These measure real time, so nothing else may run beside them.
alone="mediachecks endtoendchecks safetychecks flowchecks placementchecks"
for harness in "${harnesses[@]}"; do
  name=$(lower "$harness")
  case " $alone " in *" $name "*) ;; *) start "$name" check "$name" ;; esac
done
broken=0
settle || broken=1
for name in $alone; do
  case " $(for harness in "${harnesses[@]}"; do lower "$harness"; done | tr '\n' ' ')" in *" $name "*) start "$name" check "$name"; settle || broken=1 ;; esac
done
[ "$broken" = 0 ]
echo "TEST_OK ${harnesses[*]}"
