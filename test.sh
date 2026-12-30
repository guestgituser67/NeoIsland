#!/bin/zsh
# Runs the automatic checks and draws every state of the pill into build/snapshots.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build/snapshots build/shelf-files

SOURCES=(Sources/*.swift)
SOURCES=(${SOURCES:#Sources/main.swift})
OPTIONS=(-O -swift-version 5 -target "$(uname -m)-apple-macosx14.0")

# compile <output> <files…> -- <options…>, unless the output is already up to date
compile() {
    local out=$1 split=${@[(i)--]}
    local files=(${@[2,split-1]}) options=(${@[split+1,-1]})
    [[ -e $out && -z "$(find $files test.sh -newer "$out")" ]] && return
    rm -f "$out" # So that a failure can't be hidden by an older program.
    xcrun swiftc $OPTIONS $options $files -o "$out"
}

# The app is compiled once, optimised like the real one, and shared by all the test programs.
CORE=build/libNeoIslandCore.a
if [[ "$(cat build/sources.txt 2>/dev/null)" != "$SOURCES" ]]; then rm -f $CORE; fi # A file was added or removed.
print -r -- "$SOURCES" > build/sources.txt
compile $CORE $SOURCES -- -enable-testing -parse-as-library -wmo -emit-library -static \
    -emit-module -emit-module-path build/NeoIslandCore.swiftmodule -module-name NeoIslandCore
compiling=()
for name in main calendar dictation claude shelf; do
    source=Tests/$name/main.swift
    [[ $name == main ]] && source=Tests/main.swift
    [[ $CORE -nt build/test-$name ]] && rm -f build/test-$name
    compile build/test-$name $source -- -I build -L build -lNeoIslandCore &
    compiling+=($!)
done
for job in $compiling; do wait $job || { echo "A TEST DIDN'T COMPILE"; exit 1; }; done

# Speech for the real recogniser, made by the Mac itself. The microphone is never used.
[[ -f build/speech.wav ]] || /usr/bin/say -v Samantha -o build/speech.wav --data-format=LEI16@48000 \
    "Hello there. This is a test of dictation on my computer. Can you move the meeting to three thirty on Tuesday? Thanks, and please bring the blue folder."
CLAUDE_HOME="$(mktemp -d "$PWD/build/claude-home.XXXXXX")"

# The groups don't depend on each other, so run them at the same time.
groups_run=()
start() {
    local name=$1; shift
    groups_run+=($name)
    { "$@"; echo "exit $?" } > "build/$name.log" 2>&1 &
}
for name in logic timer music clicks island hover events together screen snapshots; do
    start $name build/test-main $name "$PWD/build/snapshots"
done
start calendar build/test-calendar
start dictation build/test-dictation build/speech.wav
start claude build/test-claude "$PWD/Resources" "$CLAUDE_HOME"
start shelf build/test-shelf "$PWD/build/shelf-files"
wait
[[ "$CLAUDE_HOME" == "$PWD"/build/claude-home.* ]] && rm -rf "$CLAUDE_HOME"

failed=0
for name in $groups_run; do
    grep -v '^exit ' "build/$name.log" || true
    grep -q '^exit 0$' "build/$name.log" || { failed=1; echo "GROUP FAILED: $name"; }
done
if [[ $failed == 1 ]]; then echo "SOME CHECKS FAILED"; exit 1; fi
echo "EVERY GROUP PASSED"
