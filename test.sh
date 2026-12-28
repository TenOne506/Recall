#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ! -f .build/Recall.app/Contents/Resources/Normal.pdf || Tools/Assets.swift -nt .build/Recall.app/Contents/Resources/Normal.pdf ]]; then
    ARCHS="$(uname -m)" bash build.sh
fi
common=(Sources/Core.swift Sources/Vault.swift Sources/Desk.swift)
xcrun swiftc -swift-version 5 "${common[@]}" Tests/CoreTests.swift -o .build/core-tests
.build/core-tests
if [[ "${1:-}" = "--core" ]]; then exit 0; fi
testapp=.build/Integration.app/Contents
mkdir -p "$testapp/MacOS"
ditto --norsrc --noextattr Resources "$testapp/Resources"
cp .build/Recall.app/Contents/Resources/Normal.pdf "$testapp/Resources/"
xcrun swiftc -swift-version 5 "${common[@]}" Sources/Reader.swift Sources/Notes.swift Tests/Integration.swift -o "$testapp/MacOS/Integration"
"$testapp/MacOS/Integration" "$@"
