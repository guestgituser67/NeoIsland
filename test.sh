#!/bin/zsh
# Runs the automatic checks and draws every state of the pill into build/snapshots.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build/snapshots
SOURCES=(Sources/*.swift)
SOURCES=(${SOURCES:#Sources/main.swift})
# compile <optimisation> <output> <files…>, unless the output is already up to date
compile() {
    [[ -x $2 && -z "$(find "${@:3}" test.sh -newer "$2")" ]] && return
    xcrun swiftc $1 -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-name NeoIslandTests \
        -framework AppKit -framework SwiftUI -framework IOKit -framework ServiceManagement \
        "${@:3}" -o "$2"
}
compile -Onone build/tests $SOURCES Tests/main.swift &
main_tests=$!
# Optimised like the app, because it measures speed. Views aren't needed here.
CALENDAR=(Sources/{ICalendar,MeetingLink,Recurrence}.swift Sources/Calendar{Agenda,Controller,Feed,Fetcher,Links,Opener,Time,TimeZones}.swift)
compile -O build/calendar-tests $CALENDAR Tests/calendar/main.swift 2> /dev/null
{ build/calendar-tests; echo "exit $?" } > build/test-calendar.log 2>&1 &
DICTATION=(Sources/{Clipboard,Microphone,Shortcut,SpeechRecognizer,TextInserter,Transcript}.swift Sources/Dictation*.swift Sources/{Settings,TimerViews,CountdownTimer}.swift)
compile -Onone build/dictation-tests $DICTATION Tests/dictation/main.swift
compile -Onone build/claude-tests Sources/Claude{Status,Monitor}.swift Tests/claude/main.swift
CLAUDE_HOME="$(mktemp -d "$PWD/build/claude-home.XXXXXX")"
{ build/claude-tests "$PWD/Resources" "$CLAUDE_HOME"; echo "exit $?" } > build/test-claude.log 2>&1 &
wait $main_tests
# Speech for the real recogniser, made by the Mac itself. The microphone is never used.
[[ -f build/speech.wav ]] || /usr/bin/say -v Samantha -o build/speech.wav --data-format=LEI16@48000 \
    "Hello there. This is a test of dictation on my computer. Can you move the meeting to three thirty on Tuesday? Thanks, and please bring the blue folder."
{ build/dictation-tests build/speech.wav; echo "exit $?" } > build/test-dictation.log 2>&1 &

# The groups don't depend on each other, so run them at the same time.
test_groups=(logic timer music clicks island hover events snapshots)
for name in $test_groups; do
    { build/tests $name "$PWD/build/snapshots"; echo "exit $?" } > "build/test-$name.log" 2>&1 &
done
wait
test_groups+=(calendar dictation claude)
[[ "$CLAUDE_HOME" == "$PWD"/build/claude-home.* ]] && rm -rf "$CLAUDE_HOME"

failed=0
for name in $test_groups; do
    grep -v '^exit ' "build/test-$name.log" || true
    grep -q '^exit 0$' "build/test-$name.log" || { failed=1; echo "GROUP FAILED: $name"; }
done
if [[ $failed == 1 ]]; then echo "SOME CHECKS FAILED"; exit 1; fi
echo "ALL PASSED"
