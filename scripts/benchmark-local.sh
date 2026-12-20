#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
mkdir -p build/perf build/module-cache
xcrun swiftc -O -target arm64-apple-macosx14.0 -I Shared/Sources/CSQLite -module-cache-path "$PWD/build/module-cache" \
  Shared/Sources/BistSync/*.swift Sources/BistCore.swift Sources/LocalInbox.swift Sources/NoteStore.swift \
  Sources/BistSync.swift Sources/CloudKitSync.swift Sources/SupabaseAuth.swift Sources/SupabaseAccount.swift \
  Sources/SupabaseSync.swift Tests/LocalPerformance.swift -lsqlite3 -o build/perf/local
build/perf/local
