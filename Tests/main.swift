@testable import NeoIslandCore
import AppKit
import SwiftUI

typealias Settings = NeoIslandCore.Settings // SwiftUI has one too.

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

_ = NSApplication.shared

/// Settings kept in memory, so testing never touches the real app's or leaves files behind.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
}
let testDefaults = MemoryDefaults()
// These two are turned on, with pretend parts, only where they are tested.
testDefaults.set(false, forKey: "showsDictation")
testDefaults.set(false, forKey: "showsClaude")
func testSettings() -> Settings { Settings(defaults: testDefaults) }

/// Dictation with nothing real behind it: no microphone, recogniser or clipboard.
final class PretendMicrophone: SoundCapturing {
    var isOn = false
    @MainActor func requestAccess() async -> Bool { true }
    @MainActor func start(into input: SpeechInput, onLevels: @escaping ([Float]) -> Void, onFailure: @escaping () -> Void) async throws { isOn = true }
    func stop() { isOn = false }
}
final class PretendRecognizer: SpeechRecognizing {
    var onPart: ((TranscriptPart) -> Void)?
    @MainActor func start(onPart: @escaping (TranscriptPart) -> Void, onFailure: @escaping () -> Void) async throws -> SpeechInput {
        self.onPart = onPart
        return SpeechInput(format: .init(standardFormatWithSampleRate: 16000, channels: 1)!) { _ in }
    }
    @MainActor func finish() async {}
    @MainActor func cancel() async {}
}
let microphone = PretendMicrophone(), recognizer = PretendRecognizer(), privateClipboard = NSPasteboard.withUniqueName()
func pretendDictation() -> DictationController {
    DictationController(session: DictationSession(recognizer: recognizer, microphone: microphone,
                                                  inserter: TextInserter(pasteboard: privateClipboard, mayPressKeys: { false }, pressPaste: {})))
}

/// Claude Code's notes, in a folder of their own.
let claudeFolder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "NeoIslandTests-\(ProcessInfo.processInfo.processIdentifier)")
func pretendClaude() -> ClaudeMonitor { ClaudeMonitor(home: claudeFolder, script: nil) }

/// test.sh runs these groups side by side:  tests <group> <snapshot folder>
let group = CommandLine.arguments[1]
let snapshotFolder = CommandLine.arguments[2]

// MARK: Shape
let display = CGRect(x: 0, y: 0, width: 1637, height: 1024)
if group == "logic" {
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
if group == "logic" {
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
    /// As macOS lists it.
    func listed(alpha: Double) -> W? {
        W(info: ["kCGWindowOwnerPID": 1, "kCGWindowLayer": 0, "kCGWindowAlpha": alpha, "kCGWindowBounds": display.dictionaryRepresentation])
    }
    check("reads a window from macOS's list", listed(alpha: 1).map { full([$0]) } == true)
    check("an invisible window as big as the screen doesn't count", listed(alpha: 0) == nil)
}

// MARK: Battery
if group == "logic" {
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

// MARK: Pop-ups
if group == "logic" {
    var q = PopupQueue()
    q.add(.battery(.low), isFree: true)
    q.add(.battery(.unplugged), isFree: true)
    check("a lesser pop-up doesn't cover an urgent one", q.current == .battery(.low))
    q.finishCurrent(); q.showNext()
    check("and isn't kept for later", q.current == nil)
    q.add(.battery(.low), isFree: false)
    check("an urgent one waits while the pill is busy", q.current == nil)
    var stale = q
    q.showNext()
    check("then shows", q.current == .battery(.low))
    stale.update { _ in nil }; stale.showNext()
    check("unless it's no longer true", stale.current == nil)
    func event(_ name: String, _ start: Double) -> CalendarEvent {
        CalendarEvent(uid: name, title: name, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: start + 60), isAllDay: false, source: UUID())
    }
    let first = event("First", 0), second = event("Second", 60)
    var due = PopupQueue()
    due.add(.calendar([first]), isFree: true)
    due.add(.calendar([second]), isFree: false) // Not free, because the pointer is on it.
    check("a second event joins the pop-up under the pointer", due.current == .calendar([first, second]))
    due.add(.calendar([event("Earlier", -60)]), isFree: false)
    if case .calendar(let all) = due.current { check("an earlier one can't take over its Join button", all.map(\.title) == ["First", "Earlier", "Second"]) }
    due.finishCurrent(); due.showNext()
    check("and isn't shown again afterwards", due.current == nil)
}

// MARK: What the small pill shows
if group == "logic" {
    func pill(event: Double? = nil, timer: Double? = nil, paused: Bool = false, claude: ClaudeState? = nil, music: Bool = false, files: Int = 0) -> SmallPill {
        SmallPill.choose(IslandActivity(secondsToEvent: event, secondsOnTimer: timer, isTimerPaused: paused, claude: claude, isMusicPlaying: music, fileCount: files))
    }
    check("files on the shelf come last", pill(files: 3) == .files(3) && pill(music: true, files: 3) == .music)
    check("Claude waiting beats a timer and a near event", pill(event: 500, timer: 900, claude: .waiting, music: true) == .claude(.waiting))
    check("but not one in its last two minutes", pill(event: 120, claude: .waiting) == .event && pill(event: 500, timer: 119, claude: .waiting) == .timer)
    check("countdowns beat Claude working or finished", pill(timer: 900, claude: .working) == .timer && pill(event: 500, claude: .finished) == .event)
    check("Claude working beats music and a paused timer", pill(paused: true, claude: .working, music: true) == .claude(.working))
    check("nothing going on", pill() == .empty)
    check("a running timer beats music", pill(timer: 900, music: true) == .timer)
    check("a near event beats music and a paused timer", pill(event: 500, paused: true, music: true) == .event)
    check("the countdown that ends first wins", pill(event: 500, timer: 499) == .timer && pill(event: 499, timer: 500) == .event)
}

// MARK: Settings
if group == "logic" {
    let fresh = Settings(defaults: MemoryDefaults())
    check("defaults", fresh.pillWidth == 180 && fresh.topInset == 2 && fresh.showsMusic && fresh.showsBattery && fresh.showsTimer
        && fresh.showsCalendar && fresh.showsDictation && fresh.showsClaude && fresh.showsShelf && fresh.dictationShortcut == .standard && fresh.hidesInFullScreen)
    let s = testSettings()
    s.dictationShortcut = Shortcut(keyCode: 2, modifiers: 4096)
    check("the shortcut is saved", testSettings().dictationShortcut == Shortcut(keyCode: 2, modifiers: 4096))
    s.pillWidth = 240; s.showsMusic = false; s.hidesInFullScreen = false
    let again = testSettings()
    check("choices are saved", again.pillWidth == 240 && !again.showsMusic && !again.hidesInFullScreen && again.showsTimer)
    testDefaults.set(9000.0, forKey: "pillWidth")
    check("silly saved values are limited", testSettings().pillWidth == 300)
    let g = PillGeometry(screen: display, topInset: 0)
    for music in [true, false] { for timer in [true, false] { for battery in [true, false] {
        s.showsMusic = music; s.showsTimer = timer; s.showsBattery = battery; s.pillWidth = 300
        let m = IslandModel(settings: s)
        check("open pill covers small pill (music \(music), timer \(timer), battery \(battery))",
              g.rect(m.size(for: .expanded)).contains(g.rect(m.size(for: .collapsed))))
    } } }
}

// MARK: Timer
if group == "timer" {
    var clock: TimeInterval = 1000
    let t = CountdownTimer(now: { clock })
    check("presets are 1 and 5 minutes", CountdownTimer.presets == [1, 5])
    check("adjustable timer starts at 10 minutes", t.customMinutes == 10)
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

// MARK: Music
if group == "music" {
    let u = "\u{1F}"
    let song = MusicScripts.parseState("playing\(u)ABC\(u)Café, \"Live\"\(u)Zoë & Co\n", app: .music)
    check("reads a song", song == Track(app: .music, id: "ABC", title: "Café, \"Live\"", artist: "Zoë & Co", isPlaying: true, artworkURL: nil))
    let spotify = MusicScripts.parseState("paused\(u)spotify:track:1\(u)T\(u)A\(u)https://i.scdn.co/image/x\n", app: .spotify)
    check("reads a Spotify song", spotify?.isPlaying == false && spotify?.artworkURL?.host == "i.scdn.co")
    check("ignores artwork that isn't https", MusicScripts.parseState("paused\(u)1\(u)T\(u)A\(u)file:///etc/passwd", app: .spotify)?.artworkURL == nil)
    check("stopped means no song", MusicScripts.parseState("\n", app: .music) == nil)
    check("reads picture data", MusicScripts.parseData("«data tdta00FFa1»\n") == Data([0, 255, 161]))
    check("rejects broken picture data", MusicScripts.parseData("«data tdta0»") == nil && MusicScripts.parseData("missing value") == nil)

    let playing = MusicStatus.track(song!), paused = MusicStatus.track(spotify!)
    check("playing beats paused", MusicController.choose([paused, playing], current: paused) == playing)
    check("a paused song beats a permission question", MusicController.choose([.needsPermission(.music), paused], current: .noAppOpen) == paused)
    check("denied is shown over nothing", MusicController.choose([.denied(.music), .noAppOpen], current: .noAppOpen) == .denied(.music))

    check("runs a script", ScriptRunner.run("return \"é\"") == .success("é\n"))
    check("recognises a refusal", ScriptRunner.run("error \"no\" number -1743") == .failure(.notPermitted))
    let began = Date()
    _ = ScriptRunner.run("delay 10", timeout: 0.5)
    check("gives up on a stuck script", Date().timeIntervalSince(began) < 2)

    // A pretend player that takes 0.3 s to answer.
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    let player = MusicController()
    var isPlaying = true
    var cover: Data?
    var coverRequests = 0
    player.look = { app in
        guard app == .spotify else { return .noAppOpen }
        let answer = isPlaying
        Thread.sleep(forTimeInterval: 0.3)
        return .track(Track(app: .spotify, id: "1", title: "T", artist: "A", isPlaying: answer))
    }
    player.fetchArtwork = { _, done in coverRequests += 1; done(cover) }
    player.start(); wait(0.5)
    check("pretend song shows", player.playingTrack != nil && player.artwork == nil)
    player.refresh(); wait(0.1)
    player.send(.playPause); isPlaying = false
    var flippedBack = false
    for _ in 0..<12 { wait(0.1); if player.playingTrack != nil { flippedBack = true } }
    check("an older answer can't undo the pause button", !flippedBack && player.status != .noAppOpen)
    let pixel = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    cover = pixel.representation(using: .png, properties: [:])
    player.refresh(); wait(0.5)
    check("a missing cover isn't fetched over and over", coverRequests == 1)
    player.pillOpened(); wait(0.5)
    check("opening the pill tries a failed cover again", coverRequests == 2 && player.artwork != nil)
    let firstCover = player.artwork
    var finishSlowly: ((Data?) -> Void)?
    player.look = { $0 == .spotify ? .track(Track(app: .spotify, id: "2", title: "T2", artist: "A", isPlaying: true)) : .noAppOpen }
    player.fetchArtwork = { _, done in finishSlowly = done }
    player.refresh(); wait(0.4)
    check("the old cover stays briefly, so it doesn't blink", player.artwork === firstCover)
    wait(1)
    check("but not beside the wrong song for long", player.artwork == nil)
    finishSlowly?(cover); wait(0.2)
    check("a slow cover still arrives", player.artwork != nil)
    player.stop()

    // The promise that matters most: scripts for a closed app must not open it.
    for app in MusicApp.allCases where NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.rawValue) != nil else {
            print("SKIP \(app.name) isn't installed"); continue
        }
        for script in [MusicScripts.state(app), MusicScripts.command(.playPause, app), MusicScripts.musicArtwork] { _ = ScriptRunner.run(script) }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        check("\(app.name) stays closed", NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty)
    }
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
if group == "clicks" {
    let settings = testSettings()
    settings.showsDictation = true
    let model = IslandModel(settings: settings, dictation: pretendDictation())
    let rig = ClickRig(model)
    let row = model.size(for: .expanded).height - 30
    rig.click(.expanded, x: 43, y: row)
    check("clicking 1m starts it", model.timer.phase == .running && model.timer.minutes == 1)
    model.timer.cancel()
    rig.click(.expanded, x: 100, y: row)
    check("clicking 5m starts it", model.timer.phase == .running && model.timer.minutes == 5)
    rig.click(.expanded, x: 110, y: row)
    check("clicking pause pauses", model.timer.phase == .paused)
    rig.click(.expanded, x: 110, y: row)
    check("clicking again resumes", model.timer.phase == .running)
    rig.click(.expanded, x: 146, y: row)
    check("clicking x cancels", model.timer.phase == .idle)
    let session = model.dictation.session
    rig.click(.expanded, x: 370, y: row) // At the right-hand end, because no battery is shown here.
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    check("clicking the microphone starts dictation", session.phase == .listening && microphone.isOn)
    rig.click(.dictating, x: 330, y: 26)
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    check("clicking stop finishes it and turns the microphone off", session.isIdle && !microphone.isOn)
    check("panel never became key", !rig.panel.isKeyWindow && !NSApp.isActive)
}

// MARK: Whole island
/// Runs the real controller, so a second pill shows (and rings once) at the top of the screen for a few seconds.
if group == "island" {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    let settings = testSettings()
    settings.hidesInFullScreen = false
    settings.showsMusic = false
    var clock: TimeInterval = 0
    let island = IslandController(settings: settings, timer: CountdownTimer(now: { clock }))
    island.start()
    let model = island.model
    check("starts small", model.presentation == .collapsed)

    island.model.battery.onEvent?(.unplugged)
    check("battery pop-up opens", model.presentation == .popup(.battery(.unplugged)) && model.size.width == 260)
    wait(3.3)
    check("battery pop-up closes by itself", model.presentation == .collapsed && model.size.width == 180)

    model.timer.start(minutes: 5)
    check("running timer keeps the pill small", model.presentation == .collapsed)
    clock = 301; model.timer.tick()
    check("alarm opens the pill", model.presentation == .timerDone)
    check("alarm sound exists", NSSound(named: "Glass") != nil)
    island.model.battery.onEvent?(.low)
    check("battery news doesn't replace the alarm", model.presentation == .timerDone)
    wait(0.5)
    model.timer.cancel()
    check("dismissing closes it", model.presentation == .collapsed)

    // A background wake with the lid shut: the timer ends while nobody can hear it.
    let workspace = NSWorkspace.shared.notificationCenter
    model.timer.start(minutes: 5)
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    clock += 301; model.timer.tick()
    island.alarm.stop() // It has rung, unheard.
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    check("rings again on waking", island.alarm.isRinging)
    island.alarm.stop()
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
    check("but not after every later sleep", model.presentation == .timerDone && !island.alarm.isRinging)
    island.alarm.start()
    model.timer.cancel()
    check("dismissing stops the ringing", !island.alarm.isRinging)

    model.timer.start(minutes: 5)
    settings.showsTimer = false
    settings.pillWidth = 220
    wait(0.2)
    check("turning the timer off cancels it", model.timer.phase == .idle)
    check("width changes at once", model.size.width == 220)
    settings.showsBattery = false
    wait(0.2)
    check("turning battery off clears it", model.battery.state == nil)
}

// MARK: Pointer and full screen
/// The real controller with a pretend pointer and window list. Coordinates are from the built-in display's top centre.
if group == "hover" {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    guard let screen = NSScreen.screens.first(where: {
        CGDisplayIsBuiltin($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0
    }) else { print("SKIP no built-in display"); exit(0) }
    var point = CGPoint(x: 0, y: 500)
    var windows: [FullScreenDetector.Window] = []
    func island() -> IslandController {
        let settings = testSettings()
        settings.showsMusic = false
        settings.hidesInFullScreen = true
        settings.showsTimer = true
        let island = IslandController(settings: settings, dictation: pretendDictation(), claude: pretendClaude())
        island.pointer = { CGPoint(x: screen.frame.midX + point.x, y: screen.frame.maxY - point.y) }
        island.listWindows = { windows }
        return island
    }
    func windowsVisible() -> Int { NSApp.windows.filter { $0 is IslandPanel && $0.isVisible }.count }
    let w = screen.frame.width, h = screen.frame.height
    let maximised = [FullScreenDetector.Window(pid: 1, layer: 0, bounds: CGRect(x: 0, y: 30, width: w, height: h - 30))]
    let fullScreen = [FullScreenDetector.Window(pid: 1, layer: 0, bounds: CGRect(x: 0, y: 0, width: w, height: h))]

    windows = maximised
    let a = island(); a.start()
    check("starts visible over a maximised window with the Dock hidden", windowsVisible() == 2)

    // A pop-up growing under a resting pointer.
    point = CGPoint(x: 0, y: 36)
    a.model.battery.onEvent?(.unplugged)
    wait(1.6)
    check("a pop-up isn't hovered by a pointer that was already there", a.model.presentation == .popup(.battery(.unplugged)))
    point.x += 5; a.mouseChanged()
    check("moving onto a pop-up does open it", a.model.presentation == .expanded)
    point.y = 500; a.mouseChanged(); wait(0.3)
    check("leaving closes it", a.model.presentation == .collapsed)

    point = CGPoint(x: 0, y: 0); a.mouseChanged()
    check("pointer pushed against the top edge opens it", a.model.presentation == .expanded)
    point.y = 500; a.mouseChanged(); wait(0.3)
    point = CGPoint(x: 89, y: 0); a.mouseChanged()
    check("but not beside the rounded end", a.model.presentation == .collapsed)
    point.y = 500; a.mouseChanged()

    // Dismissing with the pointer on the pill, then sliding up to the very top row.
    a.model.timer.start(minutes: 0)
    point = CGPoint(x: 80, y: 20); a.mouseChanged()
    a.model.timer.cancel()
    point.y = 0; a.mouseChanged()
    check("dismissing doesn't reopen the pill", a.model.presentation == .collapsed)
    point.y = 500; a.mouseChanged()

    // Turning the timer off while the alarm shows must not eat the next hover.
    a.model.timer.start(minutes: 0)
    check("alarm shows", a.model.presentation == .timerDone)
    a.model.settings.showsTimer = false; wait(0.1)
    point = CGPoint(x: 0, y: 15); a.mouseChanged()
    check("next hover works after the alarm is switched off", a.model.presentation == .expanded)
    point.y = 500; a.mouseChanged(); wait(0.3)

    // Arriving in full screen with the menu bar pulled down, which goes away 1.5 s later.
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    wait(1.5)
    windows = fullScreen
    wait(1)
    check("hides once the menu bar has gone up", windowsVisible() == 0)
    windows = maximised // The menu bar comes down again.
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
    wait(0.4)
    check("stays hidden when the menu bar comes down", windowsVisible() == 0)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    check("returns when the Space changes", windowsVisible() == 2)

    // Dropping to 20% while hidden.
    windows = fullScreen
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    a.model.battery.stop()
    a.model.battery.state = BatteryState(percent: 20, isPluggedIn: false, isCharging: false)
    a.model.battery.onEvent?(.low)
    check("no pop-up while hidden", a.model.presentation == .collapsed)
    windows = []
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    check("the low battery warning is shown afterwards", a.model.presentation == .popup(.battery(.low)))
    // Claude Code, with its notes in a throwaway folder.
    a.model.settings.showsClaude = true; wait(0.1)
    let note = claudeFolder.appending(path: "Claude/made-up-session")
    try! Data("waiting \(ProcessInfo.processInfo.processIdentifier)".utf8).write(to: note, options: .atomic)
    wait(0.6)
    check("Claude waiting shows in the small pill", a.model.smallPill == .claude(.waiting) && a.model.rows.contains(.claude))
    a.model.settings.showsClaude = false; wait(0.2)
    check("switching it off clears it", a.model.smallPill == .empty && !a.model.rows.contains(.claude) && !FileManager.default.fileExists(atPath: note.path))

    // Dictation in full screen.
    a.model.battery.stop()
    windows = fullScreen
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    a.model.settings.showsDictation = true; wait(0.2)
    check("hidden in full screen", windowsVisible() == 0)
    point = CGPoint(x: 0, y: 50) // Resting where the pill will grow.
    a.model.dictation.toggle(); wait(0.2)
    check("dictation brings the pill into view", windowsVisible() == 2 && a.model.presentation == .dictating && microphone.isOn)
    a.model.battery.onEvent?(.low); wait(1.4)
    check("nothing covers it", a.model.presentation == .dictating)
    recognizer.onPart?(TranscriptPart(text: "Hello.", isFinal: true))
    a.model.dictation.toggle(); wait(0.8)
    check("says that the text was copied, even in full screen",
          windowsVisible() == 2 && [CopyReason.needsPermission, .passwordField].contains { a.model.presentation == .dictationMessage(DictationMessage(.copied($0))!) })
    check("it was", privateClipboard.string(forType: .string) == "Hello." && !microphone.isOn)
    a.model.dictation.session.dismissMessage()
    check("then hides again, and doesn't open under a resting pointer", windowsVisible() == 0 && a.model.presentation == .collapsed)

    windows = []
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    point.y = 500; wait(0.1)
    a.model.dictation.toggle(); wait(0.2)
    a.model.settings.showsTimer = true; wait(0.1)
    a.model.timer.start(minutes: 0)
    check("an alarm waits for dictation, but rings", a.model.presentation == .dictating && a.alarm.isRinging)
    a.model.dictation.session.cancel()
    check("then takes over", a.model.presentation == .timerDone && !microphone.isOn)
    a.model.timer.cancel()
    a.model.dictation.toggle(); wait(0.2)
    a.model.settings.showsDictation = false; wait(0.2)
    check("switching dictation off turns the microphone off", !microphone.isOn && a.model.dictation.session.isIdle)
    check("never activated", !NSApp.isActive)
}

// MARK: Calendar in the island
/// Made-up calendars. Minutes are counted from now.
final class MadeUpCalendars: CalendarLinkStore {
    var links: [UUID: URL] = [:]
    var file = ""
    func load() throws -> [UUID: URL] { links }
    func save(_ links: [UUID: URL]) throws { self.links = links }

    func set(_ events: [(title: String, start: Double, length: Double, link: String)]) {
        let format = DateFormatter()
        (format.dateFormat, format.timeZone, format.locale) = ("yyyyMMdd'T'HHmmss'Z'", TimeZone(identifier: "UTC"), Locale(identifier: "en_US_POSIX"))
        let time = { (minutes: Double) in format.string(from: Date().addingTimeInterval(minutes * 60)) }
        file = "BEGIN:VCALENDAR\r\n" + events.map {
            "BEGIN:VEVENT\r\nUID:\($0.title)@example.com\r\nSUMMARY:\($0.title)\r\nDTSTART:\(time($0.start))\r\nDTEND:\(time($0.start + $0.length))\r\nLOCATION:\($0.link)\r\nEND:VEVENT\r\n"
        }.joined() + "END:VCALENDAR\r\n"
    }

    func controller() -> CalendarController {
        CalendarController(defaults: MemoryDefaults(), store: self) { [self] _, finish in
            let data = Data(file.utf8)
            DispatchQueue.global().async { finish(.success(data)) }
        }
    }
}
if group == "events" {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    let settings = testSettings()
    settings.hidesInFullScreen = false
    settings.showsMusic = true
    settings.showsTimer = true
    settings.showsBattery = true
    let madeUp = MadeUpCalendars()
    let island = IslandController(settings: settings, calendars: madeUp.controller())
    let model = island.model
    model.music.look = { _ in .noAppOpen }
    var isOnPill = false
    let screen = NSScreen.screens[0].frame
    island.pointer = { CGPoint(x: screen.midX, y: screen.maxY - (isOnPill ? 15 : 500)) }
    island.start(); wait(0.2)
    check("without calendars nothing changes", model.rows == [.music, .controls])

    madeUp.set([("Later", 200, 30, "")])
    check("adds a calendar", model.calendars.add(name: "Work", link: "webcal://example.com/made-up.ics") == nil)
    check("the link goes to the store only", madeUp.links.values.map(\.absoluteString) == ["https://example.com/made-up.ics"] || { wait(0.2); return madeUp.links.count == 1 }())
    wait(0.4)
    check("an event replaces 'No music playing'", model.rows == [.events(1), .controls])
    check("a distant event leaves the small pill alone", model.presentation == .collapsed && model.smallPill == .empty)

    madeUp.set([("Now", -5, 30, ""), ("Standup", 8, 30, "https://meet.google.com/abc-defg-hij"), ("Lunch", 60, 30, "")])
    model.calendars.refresh(); wait(0.4)
    guard case .popup(.calendar(let soon)) = model.presentation else { print("FAIL ten-minute pop-up"); exit(1) }
    check("pops up within ten minutes of an event", soon.map(\.title) == ["Standup"] && soon[0].meeting?.service == .meet)
    check("shows what's on now and next", model.calendars.upcoming.map(\.title) == ["Now", "Standup"] && model.rows == [.events(2), .controls])
    isOnPill = true; island.mouseChanged(); wait(0.1)
    check("the pop-up stays put under the pointer, so Join can be pressed", model.presentation == .popup(.calendar(soon)))
    madeUp.set([("Now", -5, 30, ""), ("Standup", 8, 30, "https://meet.google.com/abc-defg-hij"), ("Also", 7, 30, ""), ("Lunch", 60, 30, "")])
    model.calendars.refresh(); wait(0.4)
    if case .popup(.calendar(let both)) = model.presentation {
        check("even when an earlier event comes due", both.map(\.title) == ["Standup", "Also"])
    } else { check("even when an earlier event comes due", false) }
    model.calendars.onOpen?()
    check("opening something closes it", model.presentation == .collapsed)
    island.mouseChanged()
    check("and it stays closed until the pointer leaves", model.presentation == .collapsed)
    isOnPill = false; island.mouseChanged()
    check("then the small pill counts down", model.smallPill == .event)
    model.calendars.refresh(); wait(0.4)
    check("the same event doesn't pop up twice", model.presentation == .collapsed)
    isOnPill = true; island.mouseChanged()
    check("hovering opens the pill to fit", model.presentation == .expanded && model.size.height == IslandRow.height(of: [.events(2), .controls]))
    settings.showsCalendar = false; wait(0.2)
    check("switching it off removes it", model.rows == [.music, .controls] && model.smallPill == .empty)
}

// MARK: Several things at once
if group == "together" {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    let screen = NSScreen.screens[0].frame
    /// A fresh island in which only what a test needs is switched on.
    final class Scene {
        let calendars = MadeUpCalendars(), island: IslandController
        var point = CGPoint(x: 0, y: 500) // From the top centre of the screen.
        var windows: [FullScreenDetector.Window] = []
        var model: IslandModel { island.model }
        init() {
            let settings = Settings(defaults: MemoryDefaults())
            settings.showsMusic = false; settings.showsBattery = false; settings.showsClaude = false; settings.showsShelf = false
            island = IslandController(settings: settings, calendars: calendars.controller(), dictation: pretendDictation())
            let screen = NSScreen.screens[0].frame
            island.pointer = { [unowned self] in CGPoint(x: screen.midX + point.x, y: screen.maxY - point.y) }
            island.listWindows = { [unowned self] in windows }
            island.start()
            _ = model.calendars.add(name: "Work", link: "https://example.com/a.ics")
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        func load(_ events: [(title: String, start: Double, length: Double, link: String)]) {
            calendars.set(events); model.calendars.refresh()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        }
        func hover(_ y: CGFloat) { point.y = y; island.mouseChanged() }
        /// The titles in the event pop-up, if that is what the pill shows.
        var popup: [String]? {
            if case .popup(.calendar(let events)) = model.presentation { return events.map(\.title) }
            return nil
        }
        func end() { model.settings.showsDictation = false; model.settings.showsTimer = false; model.settings.showsCalendar = false; RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
    func post(_ name: Notification.Name) { NSWorkspace.shared.notificationCenter.post(name: name, object: nil) }

    var s = Scene()
    s.model.timer.start(minutes: 0)
    s.load([("Standup", 8, 30, "")])
    check("an event pop-up waits for the alarm", s.model.presentation == .timerDone)
    s.hover(20); s.model.timer.cancel()
    check("and still comes after Dismiss is clicked", s.popup == ["Standup"])
    s.model.timer.start(minutes: 0); wait(0.5); s.model.timer.cancel()
    check("a pop-up covered by the alarm comes back", s.popup == ["Standup"])
    s.model.dictation.toggle(); wait(0.2); s.hover(20); s.hover(500); s.model.dictation.session.cancel()
    check("or by dictation", s.popup == ["Standup"])
    s.end()

    s = Scene()
    s.model.dictation.toggle(); wait(0.2)
    s.load([("Moved", 5, 30, ""), ("Cancelled", 6, 30, ""), ("Stays", 7, 30, "")])
    let stays = s.model.calendars.agenda.events[2]
    s.load([("Moved", 120, 30, ""), ("Stays", 7, 30, "")])
    let isSameTime = s.model.calendars.agenda.events.contains(stays) // Unless a second passed in between.
    s.model.dictation.session.cancel()
    check("a waiting pop-up leaves out events that were moved or cancelled", s.popup == ["Stays"] || (!isSameTime && s.popup?.contains("Moved") != true))
    s.end()

    s = Scene()
    s.model.battery.state = BatteryState(percent: 15, isPluggedIn: false, isCharging: false)
    s.model.battery.onEvent?(.low)
    check("low battery shows", s.model.presentation == .popup(.battery(.low)))
    s.load([("Standup", 8, 30, "")])
    check("an event is more urgent", s.popup == ["Standup"])
    s.model.calendars.onOpen?()
    check("but the battery warning isn't lost", s.model.presentation == .popup(.battery(.low)))
    s.end()

    s = Scene()
    post(NSWorkspace.willSleepNotification)
    s.load([("Standup", 8, 30, "")])
    check("no pop-up to a sleeping Mac", s.popup == nil)
    post(NSWorkspace.didWakeNotification)
    check("it comes on waking", s.popup == ["Standup"])
    post(NSWorkspace.screensDidSleepNotification)
    check("nor to a dark display", s.popup == nil)
    post(NSWorkspace.screensDidWakeNotification)
    check("where it comes back too", s.popup == ["Standup"])
    s.end()

    s = Scene()
    for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification] {
        s.model.dictation.toggle(); wait(0.2)
        let wasOn = microphone.isOn
        post(name); wait(0.1)
        check("the microphone goes off when nobody can see the pill: \(name.rawValue)", wasOn && !microphone.isOn && s.model.dictation.session.isIdle)
    }
    post(NSWorkspace.didWakeNotification)
    s.model.dictation.toggle(); wait(0.2)
    recognizer.onPart?(TranscriptPart(text: "Hello.", isFinal: true))
    s.model.timer.start(minutes: 0)
    s.model.dictation.toggle(); wait(1)
    if case .dictationMessage = s.model.presentation { check("'Text Copied' isn't hidden by an alarm", true) } else { check("'Text Copied' isn't hidden by an alarm", false) }
    s.model.dictation.session.dismissMessage()
    check("the alarm is next", s.model.presentation == .timerDone)
    s.model.timer.cancel()

    // Dictating over a full-screen app, and stopping while its menu bar is pulled down.
    let (w, h) = (screen.width, screen.height)
    func visible() -> Bool { s.island.model.dictation.canShow() && NSApp.windows.contains { $0 is IslandPanel && $0.isVisible && $0.alphaValue > 0 && $0.frame.width > 300 } }
    let others = Set(NSApp.windows.filter { $0 is IslandPanel && $0.isVisible })
    s.windows = [.init(pid: 1, layer: 0, bounds: CGRect(x: 0, y: 0, width: w, height: h))]
    post(NSWorkspace.activeSpaceDidChangeNotification)
    let mine = others.subtracting(NSApp.windows.filter { $0 is IslandPanel && $0.isVisible })
    s.model.dictation.toggle(); wait(0.2)
    let shown = mine.contains { $0.isVisible }
    s.windows = [.init(pid: 1, layer: 0, bounds: CGRect(x: 0, y: 30, width: w, height: h - 30))]
    s.model.dictation.session.cancel(); wait(0.1)
    check("the pill leaves a full-screen app after dictation, even with the menu bar down", !mine.isEmpty && shown && !mine.contains { $0.isVisible })
    s.end()

    // What is on show must follow the model while the pill stays open.
    s = Scene()
    s.model.settings.showsShelf = true
    let folder = claudeFolder.appending(path: "Shelf")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "a.txt")
    try! Data().write(to: file)
    func picture(_ view: NSView) -> Data? {
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.tiffRepresentation
    }
    func host() -> (NSWindow, NSView) {
        let view = NSHostingView(rootView: IslandView(model: s.model).background(Color(white: 0.55)))
        view.sizingOptions = []
        view.frame = CGRect(x: 0, y: 0, width: 440, height: 340)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        wait(0.3)
        return (window, view)
    }
    func isUpToDate(_ live: NSView) -> Bool { wait(0.8); let fresh = host(); defer { _ = fresh.0 }; 
        let (a, b) = (picture(live), picture(fresh.1))
        let isSame = looksTheSame(a, b)
        if !isSame { // Leave them for a person to compare.
            for (name, data) in [("live", a), ("fresh", b)] {
                try? NSBitmapImageRep(data: data!)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshotFolder + "/differs-\(name).png"))
            }
        }
        return isSame
    }
    /// macOS rounds a few pixels differently from one drawing to the next, by one step in 255.
    func looksTheSame(_ a: Data?, _ b: Data?) -> Bool {
        guard let a = a.flatMap(NSBitmapImageRep.init), let b = b.flatMap(NSBitmapImageRep.init), let x = a.bitmapData, let y = b.bitmapData,
              a.bytesPerRow == b.bytesPerRow, a.pixelsHigh == b.pixelsHigh else { return false }
        return (0..<a.bytesPerRow * a.pixelsHigh).allSatisfy { abs(Int(x[$0]) - Int(y[$0])) <= 2 }
    }
    let live = host()
    s.model.shelf.add([file]); wait(0.3)
    check("small pill: files appear", s.model.smallPill == .files(1) && isUpToDate(live.1))
    s.model.settings.showsShelf = false
    check("small pill: and go when the shelf is switched off", s.model.smallPill == .empty && isUpToDate(live.1))
    s.model.settings.showsShelf = true; wait(0.1)
    s.hover(15)
    check("open pill: files show", s.model.rows.contains(.shelf) && isUpToDate(live.1))
    s.model.shelf.removeAll()
    check("open pill: Clear leaves nothing behind", !s.model.rows.contains(.shelf) && isUpToDate(live.1))
    s.end()
    check("never activated", !NSApp.isActive)
}

// MARK: Full screen and the lock screen, when nothing announces them
if group == "screen" {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    guard let id = NSScreen.screens.compactMap({ $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }).first(where: { CGDisplayIsBuiltin($0) != 0 })
    else { print("SKIP no built-in display"); exit(0) }
    let screen = CGDisplayBounds(id)
    let settings = Settings(defaults: MemoryDefaults())
    settings.showsMusic = false; settings.showsBattery = false; settings.showsClaude = false; settings.showsDictation = false; settings.showsShelf = false
    let madeUp = MadeUpCalendars()
    let island = IslandController(settings: settings, calendars: madeUp.controller())
    var windows: [FullScreenDetector.Window] = []
    island.pointer = { CGPoint(x: screen.midX, y: 0) }
    island.listWindows = { windows }
    island.start()
    let panels = NSApp.windows.filter { $0 is IslandPanel }
    func isVisible() -> Bool { panels.allSatisfy(\.isVisible) }
    let full = [FullScreenDetector.Window(pid: 1, layer: 0, bounds: screen)]
    wait(8.3) // The looks taken after starting are over.
    check("shows on an ordinary desktop", panels.count == 2 && isVisible())
    windows = full; wait(1); windows = []; wait(4)
    check("a window that fills the screen for a moment changes nothing", isVisible())
    windows = full; wait(5.2)
    check("hides when an app fills the screen without a new Space", !isVisible())
    windows = []; wait(5.2)
    check("comes back when it stops, without switching apps", isVisible())
    windows = full
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil); wait(1.3)
    let wasHidden = !isVisible()
    windows = []; wait(5.2)
    check("also when switching apps was what hid it", wasHidden && isVisible())
    settings.hidesInFullScreen = false; wait(0.1)
    windows = full; wait(5.2)
    check("stays when it is told not to hide", isVisible())
    windows = []

    // Waking up at the lock screen.
    func soon() -> [String]? { if case .popup(.calendar(let events)) = island.model.presentation { return events.map(\.title) } else { return nil } }
    let workspace = NSWorkspace.shared.notificationCenter
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    island.lockChanged(true)
    madeUp.set([("Standup", 8, 30, "")])
    _ = island.model.calendars.add(name: "Work", link: "https://example.com/a.ics"); wait(0.4)
    workspace.post(name: NSWorkspace.didWakeNotification, object: nil); wait(0.1)
    check("no pop-up behind the lock screen", soon() == nil)
    island.lockChanged(false)
    check("it comes when the Mac is unlocked", soon() == ["Standup"])
    island.lockChanged(true); island.lockChanged(false)
    check("and again if the Mac was locked while it was up", soon() == ["Standup"])
}

// MARK: Snapshots
/// Draws a state exactly as the app does, over a grey background so the black shape shows.
@discardableResult
func snapshot(_ name: String, _ model: IslandModel, _ presentation: Presentation) -> NSBitmapImageRep? {
    model.presentation = presentation
    model.size = model.size(for: presentation)
    let view = NSHostingView(rootView: IslandView(model: model).background(Color(white: 0.55)))
    view.sizingOptions = []
    view.frame = CGRect(x: 0, y: 0, width: 440, height: model.size.height + 20)
    let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = view
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { check("snapshot \(name)", false); return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    let url = URL(fileURLWithPath: snapshotFolder).appendingPathComponent(name + ".png")
    check("snapshot \(name)", (try? rep.representation(using: .png, properties: [:])?.write(to: url)) != nil)
    return rep
}
if group == "snapshots" {
    let settings = testSettings()
    settings.showsDictation = true
    let model = IslandModel(settings: settings, dictation: pretendDictation())
    model.battery.start()
    snapshot("collapsed", model, .collapsed)
    snapshot("expanded", model, .expanded)
    func art(_ color: NSColor) -> NSImage {
        NSImage(size: CGSize(width: 66, height: 66), flipped: false) { color.setFill(); $0.fill(); return true }
    }
    model.music.artwork = art(.systemPink)
    model.music.status = .track(Track(app: .music, id: "1", title: "A Song With Quite a Long Title That Will Not Fit", artist: "Some Artist", isPlaying: true))
    snapshot("collapsed-music", model, .collapsed)
    snapshot("expanded-music", model, .expanded)
    model.timer.start(minutes: 25)
    snapshot("collapsed-music-timer", model, .collapsed)
    model.music.artwork = nil
    model.music.status = .needsPermission(.music)
    snapshot("expanded-connect", model, .expanded)
    model.music.status = .denied(.spotify)
    snapshot("expanded-denied", model, .expanded)
    model.music.status = .noAppOpen
    snapshot("collapsed-timer", model, .collapsed)
    snapshot("expanded-timer", model, .expanded)
    snapshot("timer-done", model, .timerDone)
    snapshot("battery-unplugged", model, .popup(.battery(.unplugged)))
    model.timer.cancel()
    model.dictation.session.toggle()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    snapshot("dictation-listening", model, .dictating)
    model.dictation.session.waveform.add((0..<Waveform.count).map { 0.5 + 0.5 * sin(Float($0) * 0.9) * cos(Float($0) * 0.23) })
    recognizer.onPart?(TranscriptPart(text: "Hi Sam, thanks for sending this over so quickly. I had a look at it this morning and it is nearly there. Can you move the meeting to Tuesday?", isFinal: true))
    snapshot("dictation-talking", model, .dictating)
    // The last two lines are the same whatever came before them, if it is the newest words that show.
    func lastLines(_ words: String) -> Data? {
        model.dictation.session.cancel()
        model.dictation.session.toggle()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        recognizer.onPart?(TranscriptPart(text: words, isFinal: true))
        return snapshot("dictation-long", model, .dictating)?.tiffRepresentation
    }
    let line = String(repeating: "word ", count: 10) // Exactly one line.
    check("long dictation shows the newest words", lastLines(line + line + line + "the end") == lastLines(line + line + line + line + "the end")
        && lastLines(line + line + line + "the end") != lastLines(line + line + line + "the start"))
    model.dictation.session.cancel()
    snapshot("dictation-copied", model, .dictationMessage(DictationMessage(.copied(.needsPermission))!))
    snapshot("dictation-denied", model, .dictationMessage(DictationMessage(.failed(.microphoneDenied))!))
    model.battery.stop()
    model.battery.state = BatteryState(percent: 100, isPluggedIn: true, isCharging: false)
    snapshot("controls-full", model, .expanded)

    let madeUp = MadeUpCalendars()
    let day = IslandModel(settings: model.settings, calendars: madeUp.controller(), claude: pretendClaude())
    day.battery.start()
    day.calendars.start()
    func load(_ events: [(String, Double, Double, String)]) {
        madeUp.set(events); day.calendars.refresh()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    }
    madeUp.set([])
    _ = day.calendars.add(name: "Work", link: "https://example.com/work.ics")
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    let zoom = "https://zoom.us/j/1234567890"
    load([("Design review with the whole product team and guests", 8, 45, zoom), ("Lunch", 95, 30, "")])
    snapshot("calendar-small", day, .collapsed)
    snapshot("calendar-next", day, .expanded)
    snapshot("calendar-popup", day, .popup(.calendar(day.calendars.agenda.startingSoon(at: Date()))))
    day.music.status = .track(Track(app: .music, id: "1", title: "Song", artist: "Artist", isPlaying: true))
    load([("Design review", -3, 45, zoom), ("Lunch", 95, 30, "")])
    snapshot("calendar-now-and-next", day, .expanded)
    func say(_ states: [String]) {
        for (index, state) in states.enumerated() {
            try! Data("\(state) \(ProcessInfo.processInfo.processIdentifier)".utf8).write(to: claudeFolder.appending(path: "Claude/session-\(index)"), options: .atomic) // Like the hook.
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }
    day.claude.start()
    say(["waiting", "working", "working"])
    let paper = claudeFolder.appending(path: "Papers")
    try! FileManager.default.createDirectory(at: paper, withIntermediateDirectories: true)
    let files = ["Invoice.pdf", "Holiday photo.png", "Notes.txt"].map { paper.appending(path: $0) }
    files.forEach { try! Data().write(to: $0) }
    day.shelf.add(files)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    snapshot("everything", day, .expanded)
    check("everything at once fits its window", day.size(for: .expanded).height <= 300)
    snapshot("shelf-drag", day, .fileDrag(.files(1)))
    snapshot("shelf-unsaved", day, .fileDrag(.unsaved))
    try! FileManager.default.removeItem(at: files[2])
    day.shelf.refresh()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    day.music.status = .noAppOpen
    load([])
    snapshot("claude-waiting-small", day, .collapsed)
    say(["working", "working", "working"])
    snapshot("claude-working-small", day, .collapsed)
    say(["finished", "finished", "finished"])
    snapshot("claude-finished-small", day, .collapsed)
    say(["finished", "finished", "failed"])
    snapshot("claude-failed", day, .expanded)
    day.claude.stop()
    snapshot("shelf-one-missing", day, .expanded)
    snapshot("shelf-small", day, .collapsed)
    day.shelf.removeAll()
    snapshot("calendar-empty", day, .expanded)

    model.settings.pillWidth = 120
    model.settings.showsMusic = false
    snapshot("no-music", model, .expanded)
    model.settings.showsTimer = false
    snapshot("battery-only", model, .expanded)
    model.settings.showsBattery = false
    model.settings.showsDictation = false
    model.battery.stop()
    snapshot("all-off", model, .expanded)

    model.settings.showsDictation = true
    let settingsView = NSHostingView(rootView: SettingsView(settings: testSettings(), login: LoginItem(), model: day, recorder: ShortcutRecorder(), permissions: DictationPermissions()))
    settingsView.frame = CGRect(x: 0, y: 0, width: 440, height: 1100)
    let window = NSWindow(contentRect: settingsView.frame, styleMask: [.titled], backing: .buffered, defer: false)
    window.contentView = settingsView
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let rep = settingsView.bitmapImageRepForCachingDisplay(in: settingsView.bounds)!
    settingsView.cacheDisplay(in: settingsView.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snapshotFolder + "/settings.png"))
}

try? FileManager.default.removeItem(at: claudeFolder)
exit(failures == 0 ? 0 : 1)
