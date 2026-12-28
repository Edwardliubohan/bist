#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
python3 iOS/validate-project.py
mkdir -p build/tests build/module-cache
xcrun swiftc -D BIST_TESTING -I Shared/Sources/CSQLite -module-cache-path "$PWD/build/module-cache" \
  Shared/Sources/BistSync/*.swift Sources/*.swift iOS/PhoneTaskEditing.swift \
  iOS/Tests/PhoneTaskEditingTests.swift -lsqlite3 -o build/tests/phone-editing
build/tests/phone-editing

# The iPhone target shares these files but not the rest of Sources, so a name
# that only the Mac defines has to fail here instead of in the Xcode build.
SHARED=("${(@f)$(python3 - <<'PYTHON'
import re
from pathlib import Path
names = re.search(r"shared_names = \[(.*?)\]", Path('iOS/generate-project.py').read_text(), re.S).group(1)
print('\n'.join('Sources/' + name for name in re.findall(r"'([^']+)'", names)))
PYTHON
)}")
# `muted` sits behind os(macOS) there, and this check runs on a Mac.
print 'import SwiftUI\nlet muted = Color.secondary' > build/tests/MacNames.swift
xcrun swiftc -typecheck -parse-as-library -I Shared/Sources/CSQLite -module-cache-path "$PWD/build/module-cache" \
  Shared/Sources/BistSync/*.swift build/tests/MacNames.swift $SHARED
print 'PASS iPhone shared files compile without the Mac views'
