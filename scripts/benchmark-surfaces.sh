#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build/perf build/module-cache
sourceRoot=${1:-$PWD}
output=${2:-build/perf/surfaces}
xcrun swiftc -O -D BIST_TESTING -target arm64-apple-macosx14.0 -I "$sourceRoot/Shared/Sources/CSQLite" \
  -module-cache-path "$PWD/build/module-cache" "$sourceRoot"/Shared/Sources/BistSync/*.swift \
  "$sourceRoot"/Sources/*.swift Tests/SurfacePerformance.swift -lsqlite3 -o "$output"
"$output" "${@:3}"
