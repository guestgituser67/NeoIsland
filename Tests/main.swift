import AppKit
import SwiftUI

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

_ = NSApplication.shared

// MARK: Shape
let display = CGRect(x: 0, y: 0, width: 1637, height: 1024)
do {
    let g = PillGeometry(screen: display, topInset: 2)
    let small = IslandModel.collapsedSize(width: 180)
    let big = PillSize(width: 400, height: 120, radius: 30)
    check("small pill is centred under the top edge", g.rect(small) == CGRect(x: 728.5, y: 996, width: 180, height: 26))
    check("pill centre is inside", g.contains(CGPoint(x: 818, y: 1010), small))
    check("pill corner is outside", !g.contains(CGPoint(x: 729, y: 1021), small))
    check("open pill covers the whole small pill, so opening can't flicker", g.rect(big).contains(g.rect(small)))
    check("just outside the open pill still counts as near", g.isNear(CGPoint(x: 818, y: 1022 - 125), big))
    check("further out does not", !g.isNear(CGPoint(x: 818, y: 1022 - 130), big))
}

// MARK: Full screen
do {
    typealias W = FullScreenDetector.Window
    func full(_ w: [W], slack: CGFloat = 0) -> Bool { FullScreenDetector.isFullScreen(display: display, topSlack: slack, windows: w) }
    let r = { (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) in CGRect(x: x, y: y, width: w, height: h) }
    check("Chrome full screen (recorded from a real Mac)", full([
        W(pid: 1, layer: 0, bounds: r(0, 0, 1637, 41)), W(pid: 1, layer: 0, bounds: r(0, 41, 1637, 47)),
        W(pid: 1, layer: 0, bounds: r(0, 0, 1637, 124)), W(pid: 1, layer: 0, bounds: r(0, 88, 1637, 936))]))
    check("single full-screen window", full([W(pid: 1, layer: 0, bounds: display)]))
    check("Split View", full([W(pid: 1, layer: 0, bounds: r(0, 0, 815, 1024)), W(pid: 2, layer: 0, bounds: r(822, 0, 815, 1024))]))
    check("maximised window is not full screen", !full([W(pid: 1, layer: 0, bounds: r(0, 30, 1637, 994))]))
    check("wallpaper layer is not full screen", !full([W(pid: 1, layer: -2147483622, bounds: display)]))
    check("full screen on another display is ignored", !full([W(pid: 1, layer: 0, bounds: r(1637, 0, 1920, 1080))]))
    check("empty desktop", !full([]))
    let menuDown = [W(pid: 1, layer: 0, bounds: r(0, 30, 1637, 41)), W(pid: 1, layer: 0, bounds: r(0, 88, 1637, 936))]
    check("full screen with the menu bar pulled down needs the slack", full(menuDown, slack: 40) && !full(menuDown))
}

// MARK: Battery
do {
    func run(_ readings: [(Int, Bool)]) -> [BatteryEvent?] {
        var d = BatteryEventDetector()
        return readings.map { d.event(for: BatteryState(percent: $0.0, isPluggedIn: $0.1, isCharging: $0.1)) }
    }
    check("no pop-up at launch", run([(15, false)]) == [nil])
    check("plug in and unplug", run([(50, false), (50, true), (51, true), (51, false)]) == [nil, .pluggedIn, nil, .unplugged])
    check("warns once at 20%", run([(21, false), (20, false), (19, false), (18, false)]) == [nil, .low, nil, nil])
    check("warns when sleep skips past 20%", run([(30, false), (12, false)]) == [nil, .low])
    check("no low warning while charging", run([(21, true), (20, true)]) == [nil, nil])
    check("warns again after recharging", run([(21, false), (20, false), (20, true), (60, true), (60, false), (20, false)])
        == [nil, .low, .pluggedIn, nil, .unplugged, .low])
    print("INFO battery now:", BatteryMonitor.read().map { "\($0)" } ?? "none")
}

// MARK: Timer
do {
    var clock: TimeInterval = 1000
    let t = CountdownTimer(now: { clock })
    t.start(minutes: 5)
    check("timer starts at 5:00", t.phase == .running && CountdownTimer.format(t.secondsLeft) == "5:00")
    clock += 60.5; t.tick()
    check("counts down", t.secondsLeft == 240)
    t.pause(); clock += 500; t.tick()
    check("pause holds the time", t.phase == .paused && t.secondsLeft == 240)
    t.resume()
    check("resume carries on", t.phase == .running && t.secondsLeft == 240)
    clock += 3600; t.tick()
    check("finishes after sleeping past the end", t.phase == .finished && t.secondsLeft == 0)
    t.cancel()
    check("dismiss returns to idle", t.phase == .idle)
    t.start(minutes: 25); t.cancel(); clock += 9999; t.tick()
    check("cancelled timer never fires", t.phase == .idle)
    check("formats hours", CountdownTimer.format(3725) == "1:02:05")
    check("custom steps up", [1, 9, 10, 55, 60, 180].map { CountdownTimer.step($0, up: true) } == [2, 10, 15, 60, 70, 180])
    check("custom steps down", [1, 2, 10, 15, 60, 70].map { CountdownTimer.step($0, up: false) } == [1, 1, 9, 10, 55, 60])

    // Real clock: start with 2 s left and make sure it ends on time by itself.
    var offset: TimeInterval = 0
    let real = CountdownTimer(now: { CountdownTimer.continuousTime() + offset })
    real.start(minutes: 1)
    offset = 58; real.tick()
    let began = Date()
    while real.phase == .running, Date().timeIntervalSince(began) < 4 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    let took = Date().timeIntervalSince(began)
    check("real countdown ends on time (\(String(format: "%.2f", took)) s for 2 s)", real.phase == .finished && abs(took - 2) < 0.15)
}

// MARK: Clicking
/// Sends real mouse events to the real, never-focused panel, placed off screen.
final class ClickRig {
    let model: IslandModel
    let panel = IslandPanel()
    init(_ model: IslandModel) {
        self.model = model
        panel.setFrame(CGRect(x: -3000, y: -3000, width: 480, height: 260), display: false)
        let host = IslandHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
    }
    /// x from the pill's left edge, y from its top edge.
    func click(_ presentation: Presentation, x: CGFloat, y: CGFloat) {
        model.presentation = presentation
        model.size = model.size(for: presentation)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        let p = CGPoint(x: 240 - model.size.width / 2 + x, y: 260 - model.topInset - y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            // Queue the event instead of sending it directly, because SwiftUI tracks the press in a loop.
            NSApp.postEvent(e, atStart: false)
        }
        let end = Date().addingTimeInterval(0.25)
        while let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
    }
}
do {
    let model = IslandModel()
    let rig = ClickRig(model)
    let row = model.size(for: .expanded).height - 32
    rig.click(.expanded, x: 38, y: row)
    check("clicking 5m starts it", model.timer.phase == .running && model.timer.minutes == 5)
    rig.click(.expanded, x: 125, y: row)
    check("clicking pause pauses", model.timer.phase == .paused)
    rig.click(.expanded, x: 125, y: row)
    check("clicking again resumes", model.timer.phase == .running)
    rig.click(.expanded, x: 161, y: row)
    check("clicking x cancels", model.timer.phase == .idle)
    check("panel never became key", !rig.panel.isKeyWindow && !NSApp.isActive)
}

// MARK: Snapshots
/// Draws a state exactly as the app does, over a grey background so the black shape shows.
func snapshot(_ name: String, _ model: IslandModel, _ presentation: Presentation) {
    model.presentation = presentation
    model.size = model.size(for: presentation)
    let view = NSHostingView(rootView: IslandView(model: model).background(Color(white: 0.55)))
    view.sizingOptions = []
    view.frame = CGRect(x: 0, y: 0, width: 440, height: model.size.height + 20)
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return check("snapshot \(name)", false) }
    view.cacheDisplay(in: view.bounds, to: rep)
    let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name + ".png")
    check("snapshot \(name)", (try? rep.representation(using: .png, properties: [:])?.write(to: url)) != nil)
}
if CommandLine.arguments.count > 1 {
    let model = IslandModel()
    model.battery.start()
    snapshot("collapsed", model, .collapsed)
    snapshot("expanded", model, .expanded)
    model.timer.start(minutes: 25)
    snapshot("collapsed-timer", model, .collapsed)
    snapshot("expanded-timer", model, .expanded)
    snapshot("timer-done", model, .timerDone)
    snapshot("battery-unplugged", model, .battery(.unplugged))
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
