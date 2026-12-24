import AppKit
import Combine
import SwiftUI

/// Owns the island's windows and decides when it is open, closed or hidden.
///
/// Two windows are used:
///  - `panel` draws the pill. It is a fixed size so the animation never resizes a window, and
///    it ignores the mouse except while the pointer is on the visible black shape.
///  - `sensor` is invisible and exactly covers the small pill. It wakes us when the mouse
///    arrives, so nothing has to watch the mouse the rest of the time.
final class IslandController {
    let model: IslandModel
    private let settings: Settings
    /// Replaced in tests, which mustn't move the real pointer or need a real full-screen app.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var listWindows: () -> [FullScreenDetector.Window] = IslandController.windowsOnScreen

    private let panel = IslandPanel()
    private let sensor = IslandPanel()
    private var geometry = PillGeometry(screen: .zero, topInset: 2)

    private var isHovering = false
    private var popups = PopupQueue()
    /// The pop-up that `popupDismissal` will close.
    private var timedPopup: Popup?
    private var popupDismissal: DispatchWorkItem?
    /// Set after dismissing the alarm, so the pill closes even though the mouse is on it.
    private var ignoreHoverUntilMouseLeaves = false
    /// Where the pointer was resting when the pill grew underneath it by itself. That isn't a hover until it moves.
    private var restingPointer: CGPoint?
    let alarm = Alarm()
    private var isAsleep = false
    private var isDisplayAsleep = false
    private var finishedAsleep = false
    private var isShown = false
    /// Whether the front app is full screen, as far as can be told. See `updateVisibility`.
    private var isInFullScreen = false
    private var mouseMonitors: [Any] = []
    private var safetyTimer: Timer?
    private var pendingCollapse: DispatchWorkItem?

    /// What a file dragged over the pill is.
    private var fileDrag: FileDrag?
    private var fileDragEnd: DispatchWorkItem?
    private let nearbyDrag = NearbyFileDrag()
    /// Whether the pointer was on the small pill's shape when last looked at.
    private var wasTouching = false

    private static let maxContentHeight: CGFloat = 390
    private static let overshootMargin: CGFloat = 40

    private var laterChecks: [DispatchWorkItem] = []
    private var spaceChangePending = false
    private var settingsWatcher: AnyCancellable?
    private var contentWatcher: AnyCancellable?

    // MARK: Setup

    init(settings: Settings, timer: CountdownTimer = CountdownTimer(), calendars: CalendarController = CalendarController(),
         dictation: DictationController = DictationController(), claude: ClaudeMonitor = ClaudeMonitor()) {
        self.settings = settings
        model = IslandModel(settings: settings, timer: timer, calendars: calendars, dictation: dictation, claude: claude)
    }

    func start() {
        let tracking = makeSensingView()
        let host = IslandHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        host.frame = tracking.bounds
        host.autoresizingMask = [.width, .height]
        tracking.addSubview(host)
        panel.contentView = tracking
        panel.ignoresMouseEvents = true

        model.liquid.view = host
        nearbyDrag.isClose = { [weak self] in
            guard let self else { return false }
            // A little beyond the furthest reach of any effect.
            return self.geometry.rect(self.model.size).insetBy(dx: -140, dy: -140).contains(self.pointer())
        }
        nearbyDrag.onMove = { [weak self] in self?.pullTowardFile() }
        nearbyDrag.onEnd = { [weak self] in self?.model.liquid.release() }

        sensor.contentView = makeSensingView()
        // Setting this explicitly makes a see-through window receive the mouse.
        sensor.ignoresMouseEvents = false

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.layoutChanged()
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.recheckFullScreen(spaceChanged: true)
        }
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.recheckFullScreen(spaceChanged: false)
        }
        ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateLiquid()
        }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isAsleep = true
            self?.render(animated: false)
        }
        for (name, isAsleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.isDisplayAsleep = isAsleep
                self?.updateLiquid()
                self?.render(animated: false)
            }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.didWake() }
        model.battery.onEvent = { [weak self] in self?.show(.battery($0)) }
        model.timer.onChange = { [weak self] in self?.timerChanged() }
        model.classes.onSoon = { [weak self] in self?.show(.schoolClass($0)) }
        model.calendars.onSoon = { [weak self] in self?.show(.calendar($0)) }
        model.calendars.onOpen = { [weak self] in self?.close() }
        model.dictation.canShow = { [weak self] in self?.builtInScreen != nil }
        model.dictation.onChange = { [weak self] in self?.dictationChanged() }
        model.onDragOut = { [weak self] in self?.mouseChanged() }
        // Rows come and go, so the pill may need a new size.
        contentWatcher = Publishers.Merge5(model.music.objectWillChange, model.classes.objectWillChange, model.calendars.objectWillChange, model.claude.objectWillChange, model.shelf.objectWillChange)
            .receive(on: DispatchQueue.main).sink { [weak self] in self?.render(animated: true) }

        applySettings()
        model.shelf.refresh()
        recheckFullScreen(spaceChanged: true)
        // objectWillChange arrives just before the change, so act on the next turn of the run loop.
        settingsWatcher = settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.applySettings() }
    }

    /// Both windows notice the mouse and dragged files, because a drag arrives over the small one
    /// and carries on over the large one.
    private func makeSensingView() -> ShelfDropView {
        let view = ShelfDropView()
        view.onMouse = { [weak self] in self?.mouseChanged() }
        view.onFileDrag = { [weak self] in self?.fileDragChanged($0) }
        view.acceptsDrop = { [weak self] point in
            guard let self, case .fileDrag = self.model.presentation else { return false }
            return self.geometry.contains(point, self.model.size)
        }
        view.onDrop = { [weak self] urls in
            guard let self else { return }
            self.model.shelf.add(urls)
            self.model.liquid.swallow(at: self.pointer(), pill: self.geometry.rect(self.model.size))
        }
        return view
    }

    private func didWake() {
        isAsleep = false
        isDisplayAsleep = false
        layoutChanged()
        model.battery.refresh()
        model.lowPower.refresh()
        model.timer.tick()
        // macOS wakes briefly in the background while the lid is shut, so the timer may have
        // finished already, unheard. Ring again now that someone is here.
        if finishedAsleep, model.timer.phase == .finished { alarm.start() }
        finishedAsleep = false
        model.music.refresh(after: 1)
        model.classes.tick()
        model.calendars.wake()
        model.shelf.refresh()
    }

    private func applySettings() {
        settings.showsMusic ? model.music.start() : model.music.stop()
        settings.showsBattery ? model.battery.start() : model.battery.stop()
        settings.showsCalendar ? model.calendars.start() : model.calendars.stop()
        settings.showsClasses ? model.classes.start(reminderMinutes: settings.classReminder) : model.classes.stop()
        settings.showsDictation ? model.dictation.start(shortcut: settings.dictationShortcut) : model.dictation.stop()
        model.claude.finishedFor = TimeInterval(settings.claudeFinishedSeconds)
        settings.showsClaude ? model.claude.start() : model.claude.stop()
        if !settings.showsTimer { model.timer.cancel() }
        for window in [panel, sensor] { (window.contentView as? ShelfDropView)?.isOn = settings.showsShelf }

        updateWindowBehavior()
        updateLiquid()
        model.topInset = settings.topInset
        layoutChanged(spaceChanged: false)
    }

    /// Dictation is always in view, even over a full-screen app: it shows that the microphone is on.
    private var hidesInFullScreen: Bool { settings.hidesInFullScreen && model.dictation.session.isIdle }

    private func updateWindowBehavior() {
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if !hidesInFullScreen { behavior.insert(.fullScreenAuxiliary) }
        for window in [panel, sensor] where window.collectionBehavior != behavior { window.collectionBehavior = behavior }
    }

    // MARK: Position and visibility

    private var builtInScreen: NSScreen? {
        NSScreen.screens.first { screen in
            guard let id = Self.displayID(screen) else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    private func layoutChanged(spaceChanged: Bool = true) {
        if let screen = builtInScreen {
            geometry = PillGeometry(screen: screen.frame, topInset: model.topInset)
            let width = IslandModel.expandedWidth + Self.overshootMargin * 2
            let height = model.topInset + Self.maxContentHeight + Self.overshootMargin
            panel.setFrame(CGRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
                                  width: width, height: height), display: true)
            sensor.setFrame(geometry.hoverRect(collapsedSize), display: true)
        }
        recheckFullScreen(spaceChanged: spaceChanged)
        render(animated: false)
    }

    /// Full-screen transitions take a moment, so look again once they have settled.
    private func recheckFullScreen(spaceChanged: Bool) {
        updateVisibility(spaceChanged: spaceChanged)
        spaceChangePending = spaceChangePending || spaceChanged
        laterChecks.forEach { $0.cancel() }
        // The longer waits are for arriving in a full-screen Space with the menu bar pulled down,
        // which looks like an ordinary window until the menu bar goes away.
        laterChecks = (spaceChangePending ? [0.3, 1, 2, 4, 8] : [0.3, 1]).map { (delay: TimeInterval) in
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.updateVisibility(spaceChanged: self.spaceChangePending)
                if delay == 1 { self.spaceChangePending = false }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
    }

    private func updateVisibility(spaceChanged: Bool) {
        let show: Bool
        if let screen = builtInScreen {
            // When the menu bar slides down over a full-screen app, its windows move down too and
            // look like a maximised window. So once in full screen, allow for that until the Space changes.
            let topSlack = isInFullScreen && !spaceChanged ? 40 : screen.safeAreaInsets.top
            isInFullScreen = isFullScreen(on: screen, topSlack: topSlack)
            show = !hidesInFullScreen || !isInFullScreen
        } else {
            show = false // Lid closed with an external display: there is no built-in screen to sit on.
        }
        guard show != isShown else { return }
        isShown = show
        updateLiquid()
        if show {
            panel.orderFrontRegardless()
            sensor.orderFrontRegardless()
            render(animated: true)
        } else {
            model.dictation.session.cancel() // Never listen unseen.
            setHovering(false)
            render(animated: false)
            panel.orderOut(nil)
            sensor.orderOut(nil)
        }
        updateMouseHandling(pointer())
    }

    private func isFullScreen(on screen: NSScreen, topSlack: CGFloat) -> Bool {
        guard let id = Self.displayID(screen) else { return false }
        return FullScreenDetector.isFullScreen(display: CGDisplayBounds(id), topSlack: topSlack, windows: listWindows())
    }

    private static func windowsOnScreen() -> [FullScreenDetector.Window] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return list.compactMap { info -> FullScreenDetector.Window? in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let dict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return .init(pid: pid, layer: layer, bounds: bounds)
        }
    }

    // MARK: Mouse

    private var collapsedSize: PillSize { model.size(for: .collapsed) }

    func mouseChanged() {
        guard isShown else { return }
        let p = pointer()
        if ignoreHoverUntilMouseLeaves, !geometry.isNear(p, model.size) { ignoreHoverUntilMouseLeaves = false }
        if let rest = restingPointer, hypot(p.x - rest.x, p.y - rest.y) > 2 { restingPointer = nil }
        let onPill = geometry.isHovered(p, model.size) && !ignoreHoverUntilMouseLeaves && restingPointer == nil

        // Looks only: what follows opens the pill just as fast.
        let isTouching = geometry.isHovered(p, collapsedSize)
        if onPill, isTouching, !wasTouching, !isHovering, model.presentation == .collapsed, NSEvent.pressedMouseButtons == 0 {
            // How far the mouse last moved, so nothing has to follow it before it gets here. Here y points down.
            let step = CGGetLastMouseDelta()
            model.liquid.bump(at: p, movement: CGVector(dx: CGFloat(step.x), dy: -CGFloat(step.y)),
                              pill: geometry.rect(collapsedSize), radius: collapsedSize.radius)
        }
        wasTouching = isTouching

        if onPill {
            pendingCollapse?.cancel()
            pendingCollapse = nil
            setHovering(true)
        } else if isHovering, !geometry.isNear(p, model.size), pendingCollapse == nil {
            // A short grace period forgives a mouse that just clips the edge.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingCollapse = nil
                if !self.geometry.isNear(pointer(), self.model.size) { self.setHovering(false) }
            }
            pendingCollapse = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
        updateMouseHandling(p)
    }

    /// Only the visible shape accepts clicks. While the mouse is close we follow it to keep
    /// that exact; once it leaves, the sensor window takes over and we stop listening.
    private func updateMouseHandling(_ p: CGPoint) {
        let nearby = isShown && (model.presentation != .collapsed || isHovering || geometry.isInHoverRect(p, collapsedSize))
        if !nearby { ignoreHoverUntilMouseLeaves = false } // It has left, even if no event said so.
        panel.ignoresMouseEvents = !geometry.contains(p, model.size)
        sensor.ignoresMouseEvents = nearby

        if nearby, mouseMonitors.isEmpty {
            let movement: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
            // The global monitor sees movement over other apps; the local one, over our Settings window.
            mouseMonitors = [
                NSEvent.addGlobalMonitorForEvents(matching: movement) { [weak self] _ in self?.mouseChanged() },
                NSEvent.addLocalMonitorForEvents(matching: movement) { [weak self] event in
                    self?.mouseChanged()
                    return event
                },
            ].compactMap { $0 }
            // Catches a pointer that jumped without sending movement events.
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.mouseChanged() }
            timer.tolerance = 0.3
            RunLoop.main.add(timer, forMode: .common)
            safetyTimer = timer
        } else if !nearby, !mouseMonitors.isEmpty {
            mouseMonitors.forEach(NSEvent.removeMonitor)
            mouseMonitors = []
            safetyTimer?.invalidate()
            safetyTimer = nil
        }
    }

    // MARK: Liquid effects

    private func updateLiquid() {
        let isOff = !isShown || isDisplayAsleep || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        model.liquid.effects = isOff ? .off : settings.liquidEffects
        // Without the shelf there is nowhere to drop a file, so don't reach for one.
        nearbyDrag.isOn = model.liquid.effects != .off && settings.showsShelf
    }

    private func pullTowardFile() {
        model.liquid.pull(toward: pointer(), pill: geometry.rect(model.size), radius: model.size.radius)
    }

    // MARK: Dragged files

    /// A drag is followed exactly like the mouse; it only changes what the open pill shows.
    private func fileDragChanged(_ drag: FileDrag?) {
        fileDragEnd?.cancel()
        if let drag {
            fileDrag = drag
        } else {
            // Leaving one window may only mean the other has taken over. If the drag has left the
            // pill, it closes first, so it never flashes its usual contents on the way.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.fileDrag = nil
                // Just outside the shape still counts as near, but the usual contents may be taller.
                // Opening them would put the pill back under the file, over and over.
                if !self.geometry.isHovered(self.pointer(), self.model.size) { self.setHovering(false) }
                self.render(animated: true)
            }
            fileDragEnd = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        mouseChanged()
        render(animated: true)
    }

    private func setHovering(_ hovering: Bool) {
        guard hovering != isHovering else { return }
        isHovering = hovering
        if hovering {
            if currentPresentation == .expanded { popups.clear() }
            model.music.pillOpened()
            model.shelf.refresh()
        } else {
            fileDrag = nil
        }
        render(animated: true)
    }

    // MARK: State

    /// Pop-ups wait while nobody can see the pill, or while it shows something that matters more.
    private var isCovered: Bool {
        !isShown || isAsleep || isDisplayAsleep || model.timer.phase == .finished || !model.dictation.session.isIdle
    }

    private func show(_ popup: Popup) {
        if popup == popups.current { timedPopup = nil } // Start its time again.
        popups.update(latest)
        popups.add(popup, isFree: !isCovered && !isHovering)
        render(animated: true)
    }

    /// The pop-up as it should be now, or nil if it is no longer true.
    private func latest(_ popup: Popup) -> Popup? {
        switch popup {
        case .battery(.low): return model.battery.state?.isLow == true ? popup : nil
        case .battery: return model.battery.state != nil ? popup : nil
        case .schoolClass(let meeting): return model.classes.stillDue(meeting).map(Popup.schoolClass)
        case .calendar(let events):
            // Any of them may have been moved, cancelled or switched off meanwhile.
            let due = model.calendars.stillDue(events)
            return due.isEmpty ? nil : .calendar(due)
        }
    }

    /// Brings on a pop-up that was waiting, and gives each one its few seconds.
    private func updatePopup() {
        popups.update(latest)
        if isCovered { popups.putBack() } else if !isHovering { popups.showNext() }
        guard popups.current != timedPopup else { return }
        timedPopup = popups.current
        popupDismissal?.cancel()
        popupDismissal = nil
        guard let popup = popups.current else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Don't take a button away from under the pointer. Ask again later.
            if self.isHovering, popup.hasButton { self.timedPopup = nil } else { self.popups.finishCurrent() }
            self.render(animated: true)
        }
        popupDismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + popup.seconds, execute: work)
    }

    private func timerChanged() {
        if model.timer.phase == .finished {
            finishedAsleep = isAsleep
            alarm.start()
        } else {
            alarm.stop()
            if model.presentation == .timerDone { close() }
        }
        render(animated: true)
    }

    private func dictationChanged() {
        updateWindowBehavior()
        recheckFullScreen(spaceChanged: false)
        render(animated: true)
    }

    /// Closes the pill because its button was pressed, although the pointer is still on it.
    private func close() {
        isHovering = false
        ignoreHoverUntilMouseLeaves = true
        popups.finishCurrent()
        render(animated: true)
    }

    private var currentPresentation: Presentation {
        if model.dictation.session.isActive { return .dictating }
        // Before the alarm, which goes on ringing, because this goes away by itself.
        if let message = DictationMessage(model.dictation.session.phase) { return .dictationMessage(message) }
        if model.timer.phase == .finished { return .timerDone } // Stays until dismissed.
        if isHovering, let fileDrag { return .fileDrag(fileDrag) }
        if let popup = popups.current, !isHovering || popup.hasButton { return .popup(popup) }
        if isHovering { return .expanded }
        return .collapsed
    }

    private func render(animated: Bool) {
        updatePopup()
        let next = currentPresentation
        let size = model.size(for: next)
        guard next != model.presentation || size != model.size else { return }
        if next != model.presentation { restingPointer = isHovering || next == .collapsed ? nil : pointer() }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Opening has a little bounce; closing settles without one, like something being put away.
        let isGrowing = size.width * size.height > model.size.width * model.size.height
        let spring = isGrowing ? Animation.spring(duration: 0.42, bounce: 0.26) : .spring(duration: 0.36, bounce: 0.1)
        withAnimation(animated && !reduceMotion ? spring : nil) {
            model.presentation = next
            model.size = size
        }
        updateMouseHandling(pointer())
    }
}
