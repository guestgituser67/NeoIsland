import AppKit
import ImageIO

enum MusicStatus: Equatable {
    case noAppOpen
    case nothingPlaying(MusicApp)
    case needsPermission(MusicApp)
    case denied(MusicApp)
    case track(Track)
}

/// Follows Music and Spotify. It reacts to their change notifications and to the pill being
/// opened; it never polls and never launches either app.
final class MusicController: ObservableObject {
    @Published var status: MusicStatus = .noAppOpen
    @Published var artwork: NSImage?

    /// Replaced in tests, which shouldn't need a music app.
    var look: (MusicApp) -> MusicStatus = MusicController.look
    var fetchArtwork: (Track, @escaping (Data?) -> Void) -> Void = MusicController.fetchArtwork

    private let queue = DispatchQueue(label: "NeoIsland.music", qos: .userInitiated)
    private var isOn = false
    private var pendingRefresh: DispatchWorkItem?
    private var isAskingPermission = false
    private var artworkKey: String?
    private var artworkFailed = false
    /// Goes up with every command, so a look that began before the command is ignored.
    private var commandCount = 0
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    var playingTrack: Track? {
        if case .track(let track) = status, track.isPlaying { return track }
        return nil
    }

    /// False when all there is to say is that nothing is playing.
    var hasSomethingToShow: Bool {
        switch status {
        case .noAppOpen, .nothingPlaying: return false
        case .track, .needsPermission, .denied: return true
        }
    }

    // MARK: On and off

    func start() {
        guard !isOn else { return }
        isOn = true
        for app in MusicApp.allCases {
            distributedObservers.append(DistributedNotificationCenter.default().addObserver(
                forName: app.changeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh(after: 0.15) })
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let id = app?.bundleIdentifier, MusicApp(rawValue: id) != nil else { return }
                self?.refresh(after: 0.5)
            })
        }
        refresh()
    }

    func stop() {
        isOn = false
        distributedObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        distributedObservers = []
        workspaceObservers = []
        pendingRefresh?.cancel()
        apply(.noAppOpen)
    }

    // MARK: Reading

    /// Called when the pill opens: catches a missed notification, and gives a cover that failed
    /// to load, perhaps because Wi-Fi was still reconnecting, one more chance.
    func pillOpened() {
        if artworkFailed { artworkKey = nil }
        refresh()
    }

    /// Bursts of notifications collapse into a single look.
    func refresh(after delay: TimeInterval = 0) {
        guard isOn else { return }
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let commandsBefore = self.commandCount, look = self.look
            self.queue.async { [weak self] in
                let statuses = MusicApp.allCases.map(look)
                DispatchQueue.main.async {
                    guard let self, self.isOn, self.commandCount == commandsBefore else { return }
                    self.apply(Self.choose(statuses, current: self.status))
                }
            }
        }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func look(at app: MusicApp) -> MusicStatus {
        guard let pid = runningPID(app) else { return .noAppOpen }
        switch permission(pid: pid, ask: false) {
        case noErr: break
        case OSStatus(errAEEventNotPermitted): return .denied(app)
        case OSStatus(errAEEventWouldRequireUserConsent): return .needsPermission(app)
        default: return .noAppOpen // It quit in the meantime.
        }
        switch ScriptRunner.run(MusicScripts.state(app)) {
        case .success(let reply): return MusicScripts.parseState(reply, app: app).map(MusicStatus.track) ?? .nothingPlaying(app)
        case .failure(.notPermitted): return .denied(app)
        case .failure(.failed): return .nothingPlaying(app)
        }
    }

    /// Picks what to show when both apps are open: something playing beats something paused,
    /// and the app already on show wins a tie.
    static func choose(_ statuses: [MusicStatus], current: MusicStatus) -> MusicStatus {
        var currentApp: MusicApp?
        if case .track(let track) = current { currentApp = track.app }
        func rank(_ status: MusicStatus) -> Int {
            switch status {
            case .track(let t): return (t.isPlaying ? 50 : 40) + (t.app == currentApp ? 1 : 0)
            case .needsPermission: return 30
            case .denied: return 20
            case .nothingPlaying: return 10
            case .noAppOpen: return 0
            }
        }
        return statuses.max { rank($0) < rank($1) } ?? .noAppOpen
    }

    private func apply(_ new: MusicStatus) {
        if new != status { status = new }
        guard case .track(let track) = new else {
            artworkKey = nil
            if artwork != nil { artwork = nil }
            return
        }
        let key = track.app.rawValue + track.id
        guard key != artworkKey else { return }
        artworkKey = key
        artworkFailed = false
        // The last cover stays up while the next one loads, so skipping songs doesn't blink, but
        // not for long: the wrong cover is worse than none.
        let oldArtwork = artwork
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.artworkKey == key, self.artwork === oldArtwork else { return }
            self.artwork = nil
        }
        let fetch = fetchArtwork
        queue.async { [weak self] in
            fetch(track) { data in
                let image = data.flatMap(Self.thumbnail)
                DispatchQueue.main.async {
                    guard let self, self.artworkKey == key else { return } // The song changed while loading.
                    self.artwork = image
                    self.artworkFailed = image == nil
                }
            }
        }
    }

    // MARK: Artwork

    private static func fetchArtwork(for track: Track, completion: @escaping (Data?) -> Void) {
        if let url = track.artworkURL {
            URLSession.shared.dataTask(with: url) { data, _, _ in completion(data) }.resume()
        } else if track.app == .music, case .success(let reply) = ScriptRunner.run(MusicScripts.musicArtwork) {
            completion(MusicScripts.parseData(reply))
        } else {
            completion(nil)
        }
    }

    /// Covers can be several megabytes; keep only what the pill needs.
    static func thumbnail(_ data: Data) -> NSImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 132,
                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    // MARK: Controls

    func send(_ command: MusicScripts.Command) {
        guard case .track(var track) = status else { return }
        let app = track.app
        commandCount += 1
        if command == .playPause { // Show the change at once; the refresh below corrects it if needed.
            track.isPlaying.toggle()
            status = .track(track)
        }
        queue.async { [weak self] in
            if Self.runningPID(app) != nil { _ = ScriptRunner.run(MusicScripts.command(command, app)) }
            DispatchQueue.main.async { self?.refresh(after: 0.3) }
        }
    }

    // MARK: Permission

    /// Shows macOS's own permission question. Only called when the user presses Connect.
    func requestPermission(for app: MusicApp) {
        guard !isAskingPermission, let pid = Self.runningPID(app) else { return }
        isAskingPermission = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = Self.permission(pid: pid, ask: true) // Waits until the question is answered.
            DispatchQueue.main.async {
                self?.isAskingPermission = false
                self?.refresh()
            }
        }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func runningPID(_ app: MusicApp) -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).first { !$0.isTerminated }?.processIdentifier
    }

    private static func permission(pid: pid_t, ask: Bool) -> OSStatus {
        // Addressing the running process, rather than the app by name, can never launch it.
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }
}
