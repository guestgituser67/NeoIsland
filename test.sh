#!/bin/zsh
# Runs the automatic checks and draws every state of the pill into build/snapshots.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build/snapshots
SOURCES=(Sources/*.swift)
SOURCES=(${SOURCES:#Sources/main.swift})
xcrun swiftc -Onone -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-name NeoIslandTests \
    -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement \
    $SOURCES Tests/main.swift -o build/tests
build/tests "$PWD/build/snapshots"
