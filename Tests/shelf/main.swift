@testable import NeoIslandCore
import AppKit
import CryptoKit
import SwiftUI

typealias Settings = NeoIslandCore.Settings // SwiftUI has one too.

// tests <folder to play in>
var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}
func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
/// Waits for something that should happen soon, with plenty of slack for a busy Mac.
func soon(_ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(5)
    while !condition(), Date() < end { wait(0.02) }
    return condition()
}
_ = NSApplication.shared
NSApp.setActivationPolicy(.accessory)

final class MemoryDefaults: UserDefaults {
    var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Double, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func double(forKey key: String) -> Double { values[key] as? Double ?? 0 }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
}

let fm = FileManager.default
let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("shelf-test-\(getpid())")
try fm.createDirectory(at: folder.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
try fm.createDirectory(at: folder.appendingPathComponent(".Trash"), withIntermediateDirectories: true)

func make(_ name: String, _ text: String = UUID().uuidString) -> URL {
    let url = folder.appendingPathComponent(name)
    try! Data(text.utf8).write(to: url)
    return url
}
/// Everything about a file that using the shelf must not change.
struct Fingerprint: Equatable {
    var hash: String, inode: UInt64, size: Int64, modified: timespec, mode: mode_t, attributes: [String]
    init(_ url: URL) {
        var s = stat()
        lstat(url.path, &s)
        var isFolder: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isFolder)
        let data = isFolder.boolValue ? Data(try! fm.subpathsOfDirectory(atPath: url.path).sorted().joined().utf8) : try! Data(contentsOf: url)
        hash = SHA256.hash(data: data).description
        (inode, size, modified, mode) = (s.st_ino, s.st_size, s.st_mtimespec, s.st_mode)
        var names = [CChar](repeating: 0, count: 4096)
        let length = listxattr(url.path, &names, names.count, XATTR_NOFOLLOW)
        attributes = length <= 0 ? [] : names[..<length].split(separator: 0).map { String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }.sorted()
    }
    static func == (a: Self, b: Self) -> Bool {
        a.hash == b.hash && a.inode == b.inode && a.size == b.size && a.mode == b.mode && a.attributes == b.attributes
            && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
    }
}

// MARK: References
do {
    let defaults = MemoryDefaults()
    let shelf = FileShelf(defaults: defaults)
    let a = make("a.txt"), b = make("b with space é.pdf"), c = make("c.txt")
    let app = folder.appendingPathComponent("Pretend.app") // A package is a folder that looks like a file.
    try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let originals = [a, b, c, app]
    let before = originals.map(Fingerprint.init)

    shelf.add([a, b]); wait(0.2)
    check("adds files in the order dropped", shelf.items.map(\.name) == ["a.txt", "b with space é.pdf"])
    shelf.add([c, app]); wait(0.2)
    check("newest first, packages as one item", shelf.items.map(\.name) == ["c.txt", "Pretend.app", "a.txt", "b with space é.pdf"])
    shelf.add([a]); wait(0.2)
    check("the same file isn't added twice, but comes to the front", shelf.items.map(\.name) == ["a.txt", "c.txt", "Pretend.app", "b with space é.pdf"])
    shelf.add([folder.appendingPathComponent("elsewhere/../a.txt"), folder.appendingPathComponent("not there")]); wait(0.2)
    check("nor through another path, and a file that doesn't exist is ignored", shelf.items.count == 4)
    check("only bookmarks are saved", (defaults.values["shelf"] as? [Data])?.count == 4 && defaults.values.count == 1)

    let relaunched = FileShelf(defaults: defaults)
    check("names are back at once after a relaunch", relaunched.items.map(\.name) == shelf.items.map(\.name))
    relaunched.refresh(); wait(0.2)
    check("and the files are found", relaunched.urls.map(\.path) == shelf.urls.map(\.path) && relaunched.urls.count == 4)

    shelf.remove(shelf.items[0].id)
    check("remove takes one off", shelf.items.count == 3 && (defaults.values["shelf"] as? [Data])?.count == 3)
    shelf.removeAll()
    check("clear takes all off, for good", shelf.items.isEmpty && FileShelf(defaults: defaults).items.isEmpty)
    check("originals are untouched: contents, place, dates, permissions, attributes", originals.map(Fingerprint.init) == before)
}

// MARK: Files that move, vanish or change
do {
    let defaults = MemoryDefaults()
    let shelf = FileShelf(defaults: defaults)
    func look() { shelf.refresh(); wait(0.2) }
    var file = make("draft.txt")
    shelf.add([file]); wait(0.2)

    let renamed = folder.appendingPathComponent("final.txt")
    try fm.moveItem(at: file, to: renamed); look()
    check("follows a rename", shelf.items.map(\.name) == ["final.txt"] && !shelf.items[0].isMissing)
    let moved = folder.appendingPathComponent("elsewhere/final.txt")
    try fm.moveItem(at: renamed, to: moved); look()
    check("follows a move", shelf.urls.map(\.path) == [moved.path])
    let relaunched = FileShelf(defaults: defaults)
    check("the new place is saved", relaunched.items[0].url.path == moved.path)
    shelf.add([moved]); wait(0.2)
    check("a moved file dropped again isn't a duplicate", shelf.items.count == 1)

    try fm.moveItem(at: moved, to: file)
    shelf.add([file]); wait(0.2)
    check("nor one that moved without the shelf looking", shelf.items.count == 1 && shelf.urls.map(\.path) == [file.path])

    try Data("saved again".utf8).write(to: file, options: .atomic); look()
    check("survives an app replacing the file when it saves", shelf.urls == [file])

    let trashed = folder.appendingPathComponent(".Trash/draft.txt")
    try fm.moveItem(at: file, to: trashed); look()
    check("a file in the Trash counts as missing", shelf.items.count == 1 && shelf.items[0].isMissing && shelf.urls.isEmpty)
    try fm.moveItem(at: trashed, to: file); look()
    check("and is back if taken out again", shelf.urls.map(\.path) == [file.path])

    try fm.removeItem(at: file); look()
    check("a deleted file stays on the shelf as missing", shelf.items.count == 1 && shelf.items[0].isMissing && shelf.items[0].name == "draft.txt")
    file = make("draft.txt")
    shelf.add([file]); wait(0.2)
    check("dropping a new one with that name replaces it", shelf.items.count == 1 && !shelf.items[0].isMissing)

    let report = make("report.txt", "original"), old = folder.appendingPathComponent("old report.txt")
    shelf.removeAll(); shelf.add([report]); wait(0.2)
    try fm.moveItem(at: report, to: old); look()
    _ = make("report.txt", "a different file"); look()
    check("isn't fooled by another file that takes over the old name later", shelf.urls.map(\.path) == [old.path])
    check("and remembers that after a relaunch", FileShelf(defaults: defaults).items.map(\.name) == ["old report.txt"])

    let other = make("other.txt")
    shelf.refresh(); shelf.removeAll(); shelf.add([other]); wait(0.3)
    check("clearing while looking isn't undone", shelf.items.map(\.name) == ["other.txt"])
}

// MARK: A pretend drag
final class Promiser: NSObject, NSFilePromiseProviderDelegate {
    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "photo.jpg" }
    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        check("a promised file is never asked for", false)
        completionHandler(nil)
    }
}
let promiser = Promiser()
final class FakeDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSourceOperationMask: NSDragOperation = .every
    var draggingLocation = CGPoint.zero
    var draggingSource: Any?
    let draggingSequenceNumber = Int.random(in: 1...1_000_000)
    var draggingDestinationWindow: NSWindow?
    var draggedImageLocation = CGPoint.zero
    var draggedImage: NSImage?
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight = NSSpringLoadingHighlight.none
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions = [], for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    init(files: [URL]) { super.init(); draggingPasteboard.clearContents(); draggingPasteboard.writeObjects(files as [NSURL]) }
    /// What Photos, Mail and browsers do.
    init(promise: String) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects([NSFilePromiseProvider(fileType: promise, delegate: promiser)])
    }
    deinit { draggingPasteboard.releaseGlobally() }
}

// MARK: Dropping
do {
    let window = IslandPanel()
    window.setFrame(CGRect(x: -4000, y: -4000, width: 200, height: 100), display: false)
    let view = ShelfDropView()
    window.contentView = view
    var seen: [FileDrag?] = [], dropped: [URL] = []
    view.onFileDrag = { seen.append($0) }
    view.acceptsDrop = { $0.x < -3900 } // The left half.
    view.onDrop = { dropped = $0 }
    let one = make("one.txt"), two = make("two.txt")
    let before = [one, two].map(Fingerprint.init)

    check("takes no drags while switched off", view.registeredDraggedTypes.isEmpty)
    view.isOn = true
    check("takes files and promised files, not text or links", view.registeredDraggedTypes.contains(.fileURL)
        && !view.registeredDraggedTypes.contains(.string) && !view.registeredDraggedTypes.contains(.URL))

    let drag = FakeDrag(files: [one, two])
    drag.draggingLocation = CGPoint(x: 20, y: 50)
    check("Finder drag is answered with link, never move", view.draggingEntered(drag) == .link)
    check("reports how many files", seen == [.files(2)])
    drag.draggingSourceOperationMask = .copy
    check("copy when that's all the source allows", view.draggingUpdated(drag) == .copy)
    drag.draggingSourceOperationMask = [.move, .delete, .generic]
    check("refuses a source that only wants to move", view.draggingUpdated(drag) == [])
    drag.draggingSourceOperationMask = .every
    drag.draggingLocation.x = 150
    check("refuses outside the shape", view.draggingUpdated(drag) == [])
    view.draggingExited(drag); view.draggingEnded(drag)
    check("reports the end once", seen.last == .some(nil) && seen.filter { $0 == nil }.count == 1)
    check("drops", view.performDragOperation(drag) && dropped.map(\.path) == [one.path, two.path])

    dropped = []
    let promise = FakeDrag(promise: "public.jpeg")
    promise.draggingLocation = CGPoint(x: 20, y: 50)
    check("a photo with no file is recognised", view.draggingEntered(promise) == [] && seen.last == .unsaved)
    check("and can't be dropped", !view.performDragOperation(promise) && dropped.isEmpty)
    view.draggingExited(promise)

    seen = []
    let own = FakeDrag(files: [one])
    own.draggingSource = view; own.draggingLocation = CGPoint(x: 20, y: 50)
    check("the shelf's own files are ignored", view.draggingEntered(own) == [] && !view.performDragOperation(own) && seen.isEmpty && dropped.isEmpty)
    check("dropping didn't touch the originals", [one, two].map(Fingerprint.init) == before)
    view.isOn = false
    check("switching off stops it", view.registeredDraggedTypes.isEmpty)
}

// MARK: Dragging out
do {
    let one = make("out1.txt"), two = make("out2.txt")
    let source = ShelfDragSourceView(frame: CGRect(x: 0, y: 0, width: 56, height: 44))
    source.urls = [one, two]
    let session = unsafeBitCast(NSObject() as AnyObject, to: NSDraggingSession.self) // Never used; a real one would start a drag.
    let outside = source.draggingSession(session, sourceOperationMaskFor: .outsideApplication)
    check("other apps may only copy: no move, delete, generic or link", outside == .copy)
    for (key, allowed) in [("Option", NSDragOperation.copy), ("Command", .generic), ("Control", .link)] {
        check("holding \(key) can't allow a move or delete", outside.intersection(allowed).isDisjoint(with: [.move, .delete, .generic]))
    }
    check("nothing inside the app takes them", source.draggingSession(session, sourceOperationMaskFor: .withinApplication) == [])
    check("a drag starts on the first click", source.acceptsFirstMouse(for: nil))
    let board = NSPasteboard.withUniqueName()
    board.clearContents()
    board.writeObjects(source.draggingItems().map { $0.item as! NSPasteboardWriting })
    check("both files are on the pasteboard, as files", FileDrag.urls(on: board).map(\.path) == [one.path, two.path])
    board.releaseGlobally()
}

// MARK: The whole island
/// Runs the real controller with a pretend pointer. Its windows are moved off screen once laid out, and
/// drags are routed as macOS does: to the topmost window under the pointer that isn't ignoring the mouse.
final class DragRig {
    let island: IslandController
    let sensor: NSWindow, panel: NSWindow
    let frames: [NSWindow: CGRect]
    let screen: CGRect
    var point = CGPoint(x: 0, y: 500) // From the top centre of the screen.
    var over: NSWindow?
    var answer: NSDragOperation = []
    var history: [Presentation] = []
    var drag: FakeDrag?
    /// Whether macOS tells the island's mouse monitors about a drag that belongs to another app.
    var monitorsFire = true
    private var watcher: Any?

    init?(_ settings: Settings, timer: CountdownTimer = CountdownTimer()) {
        guard let screen = NSScreen.screens.first(where: {
            CGDisplayIsBuiltin($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! CGDirectDisplayID) != 0
        })?.frame else { return nil }
        self.screen = screen
        let already = Set(NSApp.windows)
        island = IslandController(settings: settings, timer: timer)
        var location: () -> CGPoint = { CGPoint(x: screen.midX, y: screen.maxY - 500) }
        island.pointer = { location() }
        island.listWindows = { [] }
        island.start()
        let mine = NSApp.windows.filter { !already.contains($0) && $0 is IslandPanel }.sorted { $0.frame.width > $1.frame.width }
        (panel, sensor) = (mine[0], mine[1])
        frames = [panel: panel.frame, sensor: sensor.frame]
        for window in mine { window.setFrameOrigin(CGPoint(x: -6000, y: -6000)) }
        location = { [unowned self] in CGPoint(x: self.screen.midX + self.point.x, y: self.screen.maxY - self.point.y) }
        watcher = island.model.$presentation.dropFirst().sink { [unowned self] in self.history.append($0) }
    }
    private func target() -> NSWindow? {
        let p = CGPoint(x: screen.midX + point.x, y: screen.maxY - point.y)
        return [sensor, panel].first { !$0.ignoresMouseEvents && $0.isVisible && frames[$0]!.contains(p) }
    }
    /// Moves the drag and delivers what each window would be told. The flags take a moment to reach the window server.
    func move(_ x: CGFloat, _ y: CGFloat) {
        point = CGPoint(x: x, y: y)
        for _ in 0..<3 {
            if monitorsFire, sensor.ignoresMouseEvents { island.mouseChanged() } // They only exist while the pointer is near.
            deliver()
            wait(0.012)
        }
    }
    func deliver() {
        guard let drag else { return }
        let now = target()
        if now != over { over.map(view)?.draggingExited(drag); answer = [] }
        if let now {
            let frame = frames[now]!
            drag.draggingLocation = CGPoint(x: screen.midX + point.x - frame.minX, y: screen.maxY - point.y - frame.minY)
            // The window has been moved off screen, so shift the point by the same amount.
            drag.draggingLocation.x += frame.minX - now.frame.minX
            drag.draggingLocation.y += frame.minY - now.frame.minY
            answer = now != over ? view(now).draggingEntered(drag) : view(now).draggingUpdated(drag)
        }
        over = now
    }
    func view(_ window: NSWindow) -> ShelfDropView { window.contentView as! ShelfDropView }
    @discardableResult func release() -> Bool {
        guard let drag else { return false }
        let took = over != nil && answer != [] && view(over!).performDragOperation(drag)
        if !took { over.map(view)?.draggingExited(drag) }
        [sensor, panel].forEach { view($0).draggingEnded(drag) }
        (self.drag, over, answer) = (nil, nil, [])
        return took
    }
    func hover(_ x: CGFloat, _ y: CGFloat) { point = CGPoint(x: x, y: y); island.mouseChanged() }
}
func quietSettings() -> Settings {
    let s = Settings(defaults: MemoryDefaults())
    s.showsMusic = false; s.showsBattery = false; s.hidesInFullScreen = false
    s.showsCalendar = false; s.showsDictation = false; s.showsClaude = false
    return s
}
if let rig = DragRig(quietSettings()) {
    let model = rig.island.model
    let f1 = make("rig1.txt"), f2 = make("rig2.txt")
    let before = [f1, f2].map(Fingerprint.init)

    rig.drag = FakeDrag(files: [f1, f2])
    rig.move(150, 15)
    check("a drag beside the small pill is left alone", rig.over == nil && model.presentation == .collapsed)
    rig.move(0, 60)
    check("and one below it", rig.over == nil && model.presentation == .collapsed)
    rig.move(0, 15)
    check("a drag onto the small pill opens it", model.presentation == .fileDrag(.files(2)) && rig.answer == .link)
    check("the large window takes over from the small one", rig.over == rig.panel)
    wait(0.3); rig.deliver()
    rig.move(-150, 50); rig.move(150, 60)
    check("it opened once, with no flicker", rig.history == [.fileDrag(.files(2))])
    check("the whole visible shape accepts", rig.answer == .link)
    rig.move(197, 4)
    check("its transparent corner doesn't, and lets the drag through", rig.answer == [] && rig.over == nil)
    rig.move(0, 40)
    check("coming back in works", rig.answer == .link)
    rig.move(0, 100)
    check("below the open pill the drag reaches what's underneath", rig.over == nil)
    check("leaving closes it", soon { model.presentation == .collapsed && !rig.sensor.ignoresMouseEvents })
    check("having changed only twice", rig.history == [.fileDrag(.files(2)), .collapsed])

    for (speed, step) in [("held just below", 0.0), ("slowly", 1.0)] {
        rig.move(0, 15); rig.move(0, 70)
        rig.history = []
        for i in 0..<60 { rig.move(0, 81 + CGFloat(Double(i) * step)); if step == 0 { wait(0.02) } }
        check("a file \(speed == "slowly" ? "dragged out slowly" : speed) closes the pill once, with no flicker", soon { model.presentation == .collapsed } && rig.history == [.collapsed])
        rig.move(0, 300)
    }

    rig.move(0, 15); rig.move(0, 40)
    check("drops", rig.release())
    check("both files are on the shelf", soon { model.shelf.items.count == 2 })
    check("the pill stays open and shows them", soon { model.presentation == .expanded } && model.rows == [.shelf, .controls])
    check("and is exactly tall enough", soon { model.size.height == 16 + 44 + 12 + 28 + 16 })
    rig.hover(0, 500)
    check("then closes", soon { model.presentation == .collapsed })

    rig.history = []
    rig.drag = FakeDrag(files: [f1]); rig.point = CGPoint(x: 0, y: 15); rig.deliver()
    check("letting go at once on the small pill works", rig.over == rig.sensor && rig.release())
    wait(0.3); check("without a duplicate", model.shelf.items.count == 2)
    rig.hover(0, 500); wait(0.3)

    rig.drag = FakeDrag(files: [f1]); rig.move(0, 15)
    rig.answer = []; rig.release(); wait(0.4) // Escape: the drag just ends.
    check("cancelling with Escape goes back to the ordinary open pill", model.presentation == .expanded)
    rig.hover(0, 500); wait(0.3)

    rig.drag = FakeDrag(promise: "public.jpeg"); rig.move(0, 15)
    check("a photo that isn't a file gets an explanation and is refused", model.presentation == .fileDrag(.unsaved) && rig.answer == [] && !rig.release())
    rig.hover(0, 500); wait(0.35)
    check("nothing was added", model.shelf.items.count == 2)

    // macOS might not report another app's drag once it has left our windows. The one-second check must cope.
    rig.monitorsFire = false
    rig.drag = FakeDrag(files: [f1]); rig.move(0, 15); rig.move(0, 40)
    check("without mouse events a drag still opens the pill and is accepted", model.presentation == .fileDrag(.files(1)) && rig.answer == .link)
    rig.point = CGPoint(x: 0, y: 500); wait(1.7)
    check("and it closes by itself", model.presentation == .collapsed)
    rig.release()
    rig.monitorsFire = true

    model.timer.start(minutes: 0)
    rig.drag = FakeDrag(files: [f1]); rig.move(0, 15)
    check("the alarm isn't covered", model.presentation == .timerDone && rig.answer == [])
    rig.release(); model.timer.cancel(); rig.hover(0, 500); wait(0.3)

    model.settings.showsShelf = false; wait(0.1)
    check("switched off: no drags, no row, references kept", rig.view(rig.sensor).registeredDraggedTypes.isEmpty
        && rig.view(rig.panel).registeredDraggedTypes.isEmpty && model.rows == [.controls] && model.shelf.items.count == 2)
    check("never activated, never key", !NSApp.isActive && !rig.panel.isKeyWindow)
    check("the originals are untouched after all that", [f1, f2].map(Fingerprint.init) == before)
} else { print("SKIP no built-in display") }

// MARK: Clicking tiles
/// Sends mouse events to our own window through the app's queue, as the project's ClickRig does. Nothing outside this process sees them.
do {
    let settings = quietSettings()
    let model = IslandModel(settings: settings)
    let one = make("click1.txt"), two = make("click2.txt")
    let before = [one, two].map(Fingerprint.init)
    model.shelf.add([one, two]); wait(0.2)
    let panel = IslandPanel()
    panel.setFrame(CGRect(x: -3000, y: -3000, width: 480, height: 260), display: false)
    let host = IslandHostingView(rootView: IslandView(model: model))
    host.sizingOptions = []
    panel.contentView = host
    panel.orderFrontRegardless()
    model.presentation = .expanded; model.size = model.size(for: .expanded); wait(0.6)
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 240 - model.size.width / 2 + x, y: 260 - model.topInset - y) }
    func click(_ x: CGFloat, _ y: CGFloat) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: point(x, y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!, atStart: false)
        }
        let end = Date().addingTimeInterval(0.3)
        while let e = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
    }
    func source(_ x: CGFloat, _ y: CGFloat) -> [String]? {
        (host.hitTest(host.superview!.convert(point(x, y), from: nil)) as? ShelfDragSourceView)?.urls.map(\.lastPathComponent)
    }
    check("the first tile drags everything", source(16 + 28, 16 + 22) == ["click1.txt", "click2.txt"])
    check("the others drag one file each", source(16 + 60 + 28, 16 + 22) == ["click1.txt"] && source(16 + 120 + 28, 16 + 35) == ["click2.txt"])
    click(16 + 60 + 28, 16 + 22)
    check("clicking a tile does nothing", model.shelf.items.count == 2)
    click(16 + 60 + 44, 16 + 8)
    check("one click on its cross takes a file off", model.shelf.items.map(\.name) == ["click2.txt"])
    click(400 - 16 - 20, 16 + 22)
    check("Clear empties the shelf", model.shelf.items.isEmpty)
    check("and the files are still there, unchanged", [one, two].map(Fingerprint.init) == before)
    check("the panel never became key", !panel.isKeyWindow && !NSApp.isActive)
    panel.orderOut(nil)
}

try? fm.removeItem(at: folder)
print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
