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

# The groups don't depend on each other, so run them at the same time.
test_groups=(logic timer music clicks island hover snapshots)
for name in $test_groups; do
    { build/tests $name "$PWD/build/snapshots"; echo "exit $?" } > "build/test-$name.log" 2>&1 &
done
wait

failed=0
for name in $test_groups; do
    grep -v '^exit ' "build/test-$name.log" || true
    grep -q '^exit 0$' "build/test-$name.log" || { failed=1; echo "GROUP FAILED: $name"; }
done
if [[ $failed == 1 ]]; then echo "SOME CHECKS FAILED"; exit 1; fi
echo "ALL PASSED"
