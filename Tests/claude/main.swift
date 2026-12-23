@testable import NeoIslandCore
import Foundation

// Usage: tests <folder with claude-hook.sh and claude-settings-hooks.json> <empty scratch folder>
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let scratch = URL(fileURLWithPath: CommandLine.arguments[2])
let files = FileManager.default

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

// MARK: Deciding

let start = Date(timeIntervalSince1970: 1_800_000_000)
func note(_ session: String, _ state: ClaudeState, agent: String? = nil, at seconds: TimeInterval = 0) -> ClaudeNote {
    ClaudeNote(session: session, agent: agent, state: state, process: 100, date: start.addingTimeInterval(seconds))
}
func urgent(_ notes: [ClaudeNote], after seconds: TimeInterval = 1) -> ClaudeState? {
    ClaudeStatus(notes: notes, now: start.addingTimeInterval(seconds)).mostUrgent
}

check("nothing happening", urgent([]) == nil)
check("waiting beats working and finished", urgent([note("a", .finished), note("b", .working), note("c", .waiting)]) == .waiting)
check("working beats finished", urgent([note("a", .finished), note("b", .working)]) == .working)
check("working beats an error elsewhere", urgent([note("a", .failed), note("b", .working)]) == .working)
check("counts conversations, not files", ClaudeStatus(notes: [note("a", .working), note("a", .working, agent: "x"), note("b", .working)], now: start).counts == [.working: 2])
check("a waiting subagent isn't hidden by its busy siblings",
      urgent([note("a", .working, at: 5), note("a", .waiting, agent: "x"), note("a", .working, agent: "y", at: 6)], after: 7) == .waiting)
check("not finished while a background subagent works", urgent([note("a", .finished, at: 5), note("a", .working, agent: "x")], after: 6) == .working)
check("finished shows for five minutes", urgent([note("a", .finished)], after: 299) == .finished && urgent([note("a", .finished)], after: 300) == nil)
check("abandoned work is forgotten after 20 minutes", urgent([note("a", .working)], after: 1199) == .working && urgent([note("a", .working)], after: 1200) == nil)
check("a question left overnight still shows", urgent([note("a", .waiting)], after: 8 * 3600) == .waiting)
check("a date in the future is ignored", urgent([note("a", .finished, at: 3600)]) == nil)
check("knows when to look again", ClaudeStatus.nextExpiry(of: [note("a", .working), note("b", .finished, at: 10)], now: start.addingTimeInterval(20)) == start.addingTimeInterval(310))
check("nothing to look again for", ClaudeStatus.nextExpiry(of: [note("a", .finished)], now: start.addingTimeInterval(999)) == nil)

// MARK: Reading untrusted files

func parse(_ name: String, _ text: String) -> ClaudeNote? { ClaudeNote(name: name, contents: Data(text.utf8), date: start) }
check("reads a main note", parse("0f9d-1", "waiting 42\n") == ClaudeNote(session: "0f9d-1", agent: nil, state: .waiting, process: 42, date: start))
check("reads a subagent note", parse("0f9d-1.agent-7", "working 42\n")?.agent == "agent-7")
for (name, text) in [("a", ""), ("a", "waiting"), ("a", "waiting x"), ("a", "waiting 0"), ("a", "waiting 1"), ("a", "waiting -5"), ("a", "sleeping 42"),
                     ("a", "waiting 42 more"), ("a", "waiting 99999999999999999999"), ("a", "waiting 42" + String(repeating: " ", count: 40)),
                     (".123", "waiting 42"), ("a.", "waiting 42"), ("a.b.c", "waiting 42"), ("a b", "waiting 42"), ("é", "waiting 42"), ("", "waiting 42")] {
    check("refuses \(name.debugDescription) containing \(text.prefix(20).debugDescription)", parse(name, text) == nil)
}
check("refuses bytes that aren't text", ClaudeNote(name: "a", contents: Data([0xff, 0xfe, 0x00, 0x20, 0x34]), date: start) == nil)

// MARK: The hook, run exactly as the settings say

let secret = "FAKE-SECRET-PROMPT-7731"
let home = scratch.appending(path: "home dir")
let temporary = scratch.appending(path: "tmp")
let island = home.appending(path: "Library/Application Support/NeoIsland")
let notes = island.appending(path: "Claude")
let script = source.appending(path: "claude-hook.sh")
try files.createDirectory(at: notes, withIntermediateDirectories: true)
try files.createDirectory(at: temporary, withIntermediateDirectories: true)
try files.copyItem(at: script, to: island.appending(path: "claude-hook.sh"))

let settings = try JSONSerialization.jsonObject(with: Data(contentsOf: source.appending(path: "claude-settings-hooks.json"))) as! [String: [String: [[String: Any]]]]
let commands = settings["hooks"]!.mapValues { (($0[0]["hooks"] as! [[String: Any]])[0])["command"] as! String }

/// A made-up hook input with the fake secret in every field that could hold something private.
func payload(_ event: String, session: String = "sess-1", agent: String? = nil, extra: [String: Any] = [:]) -> Data {
    var json: [String: Any] = ["session_id": session, "transcript_path": "/Users/x/\(secret).jsonl", "cwd": "/Users/x/\(secret)", "hook_event_name": event,
                               "permission_mode": "default", "prompt": "\(secret) \"agent_id\":\"decoy\" \u{1F600}\n", "last_assistant_message": secret, "message": secret,
                               "tool_name": "Write", "tool_input": ["agent_id": "decoy", "file_path": "/\(secret)", "content": "let a = \"\(secret)\"", "nothing": NSNull()] as [String: Any],
                               "tool_calls": [["tool_name": "Read", "tool_response": secret]], "error_details": secret, "requested_schema": [secret: 1]]
    json["agent_id"] = agent
    json.merge(extra) { $1 }
    return try! JSONSerialization.data(withJSONObject: json)
}

struct Run { var status: Int32; var output: String }
@discardableResult
func hook(_ event: String, session: String? = "sess-1", agent: String? = nil, input: Data? = nil, shell: String = "/bin/sh", home: URL = home) -> Run {
    let process = Process(), out = Pipe(), stdin = Pipe()
    process.executableURL = URL(fileURLWithPath: shell)
    process.arguments = ["-c", commands[event]!]
    var environment = ["HOME": home.path, "TMPDIR": temporary.path, "PATH": "/usr/bin:/bin"]
    environment["CLAUDE_CODE_SESSION_ID"] = session
    process.environment = environment
    process.standardInput = stdin
    process.standardOutput = out
    process.standardError = out
    let done = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in done.signal() }
    try! process.run()
    // Like Claude Code, carry on if the hook closes its input without reading it all.
    signal(SIGPIPE, SIG_IGN)
    try? stdin.fileHandleForWriting.write(contentsOf: input ?? payload(event, session: session ?? "", agent: agent))
    try? stdin.fileHandleForWriting.close()
    let output = out.fileHandleForReading.readDataToEndOfFile()
    done.wait()
    return Run(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self))
}
func listing() -> [String] { try! files.contentsOfDirectory(atPath: notes.path).sorted() }
func text(_ name: String) -> String? { try? String(contentsOf: notes.appending(path: name), encoding: .utf8) }
func clear() { for name in listing() { try! files.removeItem(at: notes.appending(path: name)) } }
let me = ProcessInfo.processInfo.processIdentifier

check("settings cover the 12 events", commands.count == 12 && commands.allSatisfy { $1.contains("claude-hook.sh\" \($0) $PPID ") && $1.hasSuffix("|| true") })

var silent = true
for (event, agent, file, state) in [
    ("UserPromptSubmit", nil, "sess-1", "working"), ("PermissionRequest", nil, "sess-1", "waiting"), ("PostToolBatch", nil, "sess-1", "working"),
    ("PreToolUse", nil, "sess-1", "waiting"), ("Elicitation", nil, "sess-1", "waiting"), ("ElicitationResult", nil, "sess-1", "working"),
    ("Stop", nil, "sess-1", "finished"), ("StopFailure", nil, "sess-1", "failed"),
    ("SubagentStart", "agent-7", "sess-1.agent-7", "working"), ("PermissionRequest", "agent-7", "sess-1.agent-7", "waiting"), ("PostToolBatch", "agent-7", "sess-1.agent-7", "working"),
] as [(String, String?, String, String)] {
    let run = hook(event, agent: agent)
    silent = silent && run.status == 0 && run.output.isEmpty
    check("\(event)\(agent == nil ? "" : " in a subagent") records \(state) and Claude's process id", text(file) == "\(state) \(me)\n")
}
check("a decoy agent_id inside a prompt or tool input is ignored", listing() == ["sess-1", "sess-1.agent-7"])
let mode = try files.attributesOfItem(atPath: notes.appending(path: "sess-1").path)[.posixPermissions] as! Int
check("only the user can read the notes", mode == 0o600)
hook("SubagentStop", agent: "agent-7")
check("SubagentStop removes that subagent only", listing() == ["sess-1"])
hook("SubagentStop")
check("an internal helper stopping changes nothing", text("sess-1") == "failed \(me)\n")
hook("SubagentStart", agent: "agent-8"); hook("UserPromptSubmit", session: "sess-10")
hook("Interrupt")
check("Interrupt clears that session and its subagents only", listing() == ["sess-10"])
hook("SessionEnd", session: "sess-10")
check("SessionEnd leaves nothing behind", listing().isEmpty)

// Nothing private may reach the disk at all, not just the notes.
for event in commands.keys.sorted() where !["Interrupt", "SessionEnd"].contains(event) { hook(event, agent: "agent-9") }
let grep = Process()
grep.executableURL = URL(fileURLWithPath: "/usr/bin/grep")
grep.arguments = ["-rlaF", secret, home.path, temporary.path]
let found = Pipe()
grep.standardOutput = found
try grep.run()
let leaks = String(decoding: found.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
let names = try files.subpathsOfDirectory(atPath: scratch.path)
check("the fake prompt is nowhere on disk, in names or contents", leaks.isEmpty && !names.contains { $0.contains(secret) })
check("no temporary files were made", try files.contentsOfDirectory(atPath: temporary.path).isEmpty)
clear()

func quiet(_ run: Run) { silent = silent && run.status == 0 && run.output.isEmpty }
quiet(hook("Stop", session: nil)); quiet(hook("Stop", session: "")); quiet(hook("Stop", session: "../../escape")); quiet(hook("Stop", session: "a b")); quiet(hook("Stop", session: "*"))
quiet(hook("PermissionRequest", agent: "../../../escape")); quiet(hook("PermissionRequest", agent: "a\nb")); quiet(hook("PermissionRequest", agent: "x.y"))
check("odd session and agent ids write nothing", listing().isEmpty && !files.fileExists(atPath: island.appending(path: "escape").path))
quiet(hook("PermissionRequest", input: Data("{ not json".utf8)))
check("unreadable input still counts for the main conversation", text("sess-1") == "waiting \(me)\n")
quiet(hook("PermissionRequest", input: Data()))
let big = payload("PostToolBatch", agent: "agent-7", extra: ["tool_response": String(repeating: "\(secret) \"line\"\n", count: 100_000)])
quiet(hook("PostToolBatch", input: big)); quiet(hook("UserPromptSubmit", input: big))
check("copes with \(big.count / 1_000_000) MB of input", text("sess-1.agent-7") == "working \(me)\n" && text("sess-1") == "working \(me)\n")
quiet(hook("PermissionRequest", shell: "/bin/dash"))
clear()

try files.createSymbolicLink(at: notes.appending(path: "sess-1"), withDestinationURL: scratch.appending(path: "victim"))
try Data("precious".utf8).write(to: scratch.appending(path: "victim"))
quiet(hook("Stop"))
check("a planted link is replaced, not followed", try String(contentsOf: scratch.appending(path: "victim"), encoding: .utf8) == "precious" && text("sess-1") == "finished \(me)\n")
clear()

try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: notes.path)
quiet(hook("Stop"))
try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: notes.path)
let elsewhere = scratch.appending(path: "without NeoIsland")
try files.createDirectory(at: elsewhere, withIntermediateDirectories: true)
for event in commands.keys { quiet(hook(event, home: elsewhere)) }
check("does nothing if NeoIsland was removed", try files.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
try files.moveItem(at: notes, to: island.appending(path: "off"))
quiet(hook("Stop"))
check("does nothing if the feature is off", !files.fileExists(atPath: notes.path))
try files.moveItem(at: island.appending(path: "off"), to: notes)
try Data("if then (".utf8).write(to: island.appending(path: "claude-hook.sh"))
quiet(hook("Stop"))
try files.removeItem(at: island.appending(path: "claude-hook.sh"))
try files.copyItem(at: script, to: island.appending(path: "claude-hook.sh"))
check("every run was silent and exited 0, even with a broken script", silent)

DispatchQueue.concurrentPerform(iterations: 60) { i in hook(["PostToolBatch", "PermissionRequest"][i % 2], session: "many-\(i % 20)", agent: i % 3 == 0 ? nil : "agent-\(i % 3)") }
check("60 hooks at once leave only whole notes", !listing().isEmpty && listing().allSatisfy { ClaudeNote(name: $0, contents: Data((text($0) ?? "").utf8), date: start) != nil })
clear()
try files.removeItem(at: island)

// MARK: Watching

func wait(upTo seconds: Double = 3, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return done()
}
func pause(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func put(_ name: String, _ text: String, age: TimeInterval = 0) {
    let draft = notes.appending(path: ".test")
    try! Data(text.utf8).write(to: draft)
    try! files.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: draft.path)
    rename(draft.path, notes.appending(path: name).path)
}
/// Stands in for a Claude Code process.
func fakeClaude() -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sleep")
    p.arguments = ["60"]
    try! p.run()
    return p
}

var offset: TimeInterval = 0
let monitor = ClaudeMonitor(home: island, script: script, now: { Date().addingTimeInterval(offset) })
monitor.start()
check("turning it on installs the script and the folder", files.contentsEqual(atPath: script.path, andPath: island.appending(path: "claude-hook.sh").path) && files.fileExists(atPath: notes.path))
check("starts with nothing", monitor.status.mostUrgent == nil)

let began = Date()
hook("UserPromptSubmit")
check("notices work", wait { monitor.status.mostUrgent == .working })
print(String(format: "     hook start to pill: %.0f ms", Date().timeIntervalSince(began) * 1000))
hook("PermissionRequest", agent: "agent-1"); hook("PostToolBatch", agent: "agent-2")
check("notices waiting", wait { monitor.status.mostUrgent == .waiting })
hook("SubagentStop", agent: "agent-1"); hook("SubagentStop", agent: "agent-2"); hook("Stop")
check("notices finishing", wait { monitor.status.mostUrgent == .finished })
hook("UserPromptSubmit"); hook("Interrupt")
check("an interrupted turn clears", wait { monitor.status.mostUrgent == nil })

let claude = fakeClaude()
put("crash", "working \(claude.processIdentifier)\n")
check("sees another program's session", wait { monitor.status.mostUrgent == .working })
claude.terminate()
check("a crashed session clears by itself", wait { monitor.status.mostUrgent == nil })
check("and its file is removed", listing().isEmpty)

var changes = 0
let watching = monitor.$status.dropFirst().sink { _ in changes += 1 }
hook("PermissionRequest"); hook("PostToolBatch")
pause(0.6)
check("a permission answered at once never shows as waiting", changes == 1 && monitor.status.mostUrgent == .working)
watching.cancel()
hook("Interrupt")

put("huge", String(repeating: "x", count: 5_000_000)); mkfifo(notes.appending(path: "pipe").path, 0o600)
try files.createSymbolicLink(at: notes.appending(path: "link"), withDestinationURL: script)
try files.createDirectory(at: notes.appending(path: "folder"), withIntermediateDirectories: true)
put("reused", "waiting \(me)\n", age: 3600); put("junk", "hello", age: 3600)
pause(0.6)
check("junk, pipes, links and old process ids are ignored", monitor.status.mostUrgent == nil)
check("junk and dead notes are tidied away", !listing().contains("reused") && !listing().contains("junk"))
hook("Stop")
check("still works next to junk", wait { monitor.status.mostUrgent == .finished })
offset = 299.2 // Nearly five minutes later. The next event sets the timer.
hook("SubagentStart", agent: "agent-1"); hook("SubagentStop", agent: "agent-1")
check("finished goes away by itself", wait { monitor.status.mostUrgent == nil })
offset = 0

try files.removeItem(at: island)
check("the folder comes back if it is deleted", wait { files.fileExists(atPath: notes.path) && files.fileExists(atPath: island.appending(path: "claude-hook.sh").path) })
hook("UserPromptSubmit")
check("and is watched again", wait { monitor.status.mostUrgent == .working })

let second = ClaudeMonitor(home: island, script: script)
second.start()
check("a restarted NeoIsland picks up where things are", second.status.mostUrgent == .working)
weak var released: ClaudeMonitor?
do { let third = ClaudeMonitor(home: island, script: script); third.start(); released = third }
pause(0.4)
check("no leak", released == nil)

monitor.stop()
check("turning it off removes the notes and clears the pill", !files.fileExists(atPath: notes.path) && monitor.status == ClaudeStatus())
second.stop()
hook("UserPromptSubmit")
check("hooks then do nothing", !files.fileExists(atPath: notes.path))

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
