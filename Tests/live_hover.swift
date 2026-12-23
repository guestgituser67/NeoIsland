// Live check against the running app. Briefly moves the pointer, asks macOS which window
// would receive a click at each point, then puts the pointer back. Clicks nothing.
import AppKit

_ = NSApplication.shared
let screen = NSScreen.screens.first {
    CGDisplayIsBuiltin($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0
}!
let mainHeight = NSScreen.screens[0].frame.height
let midX = screen.frame.midX, top = screen.frame.maxY

func windows() -> [Int: CGRect] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], 0) as! [[String: Any]]
    var out: [Int: CGRect] = [:]
    for w in list where w["kCGWindowOwnerName"] as? String == "NeoIsland" && w["kCGWindowLayer"] as? Int == 25 {
        let b = CGRect(dictionaryRepresentation: w["kCGWindowBounds"] as! CFDictionary)!
        // The menu bar icon is also ours; it isn't centred on the screen.
        if abs(b.midX - midX) < 2 { out[w["kCGWindowNumber"] as! Int] = b }
    }
    return out
}
func pause(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
func move(_ x: CGFloat, _ fromTop: CGFloat, wait: Double = 0.7) {
    CGWarpMouseCursorPosition(CGPoint(x: x, y: mainHeight - (top - fromTop)))
    pause(wait)
}
func ours(_ x: CGFloat, _ fromTop: CGFloat) -> Bool {
    let n = NSWindow.windowNumber(at: CGPoint(x: x, y: top - fromTop), belowWindowWithWindowNumber: 0)
    return windows()[n] != nil
}
var failures = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failures += 1 } }

guard !windows().isEmpty else { print("NeoIsland isn't on screen"); exit(2) }
let saved = NSEvent.mouseLocation
// Record every app that comes to the front; NeoIsland must never be one of them.
var fronted = [NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"]
let watcher = NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    fronted.append(app?.localizedName ?? "unknown")
}

move(midX, 500)
check("collapsed: pill receives mouse", ours(midX, 15))
check("collapsed: just below pill passes through", !ours(midX, 36))
check("collapsed: beside pill passes through", !ours(midX + 170, 15))
check("collapsed: where the open pill would be passes through", !ours(midX, 45))

move(midX, 15)
check("hover opens it", ours(midX, 45))
move(midX + 190, 40)
check("moving inside keeps it open", ours(midX + 190, 40))
move(midX + 199, 3, wait: 1.6) // teleporting sends no events, so wait for the 1 s safety check
check("open: transparent corner passes through", !ours(midX + 199, 3))
move(midX + 212, 40, wait: 1.6)
check("open: outside passes through and closes it", !ours(midX + 212, 40) && !ours(midX, 45))

// Sweep over the small pill's bottom edge; it must not end up stuck open.
for i in 0..<20 { move(midX, i % 2 == 0 ? 27 : 30, wait: 0.03) }
move(midX, 500, wait: 1.6)
check("closed again after edge sweep", !ours(midX, 45))
check("never took focus (frontmost: \(fronted.joined(separator: " > ")))", !fronted.contains("NeoIsland"))

CGWarpMouseCursorPosition(CGPoint(x: saved.x, y: mainHeight - saved.y))
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
