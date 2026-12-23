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
    snapshot("battery-unplugged", model, .battery(.unplugged))
}

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
