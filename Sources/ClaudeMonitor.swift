import Foundation

/// Watches the folder that claude-hook.sh writes to. macOS says when it changes, so there is no polling.
final class ClaudeMonitor: ObservableObject {
    @Published private(set) var status = ClaudeStatus()

    /// How long "Finished" stays, from Settings.
    var finishedFor = ClaudeState.finished.lifetime {
        didSet { if finishedFor != oldValue, folderWatch != nil { refreshSoon() } }
    }

    private let home: URL
    private let script: URL?
    private let now: () -> Date
    private var folderWatch: DispatchSourceFileSystemObject?
    private var processWatches: [pid_t: DispatchSourceProcess] = [:]
    private var pendingRefresh: DispatchWorkItem?
    private var expiry: DispatchWorkItem?

    private static let maxFiles = 500

    /// `home` is NeoIsland's folder in Application Support. `script` is the copy of claude-hook.sh inside the app.
    init(home: URL = .applicationSupportDirectory.appending(path: "NeoIsland"),
         script: URL? = Bundle.main.url(forResource: "claude-hook", withExtension: "sh"),
         now: @escaping () -> Date = Date.init) {
        self.home = home
        self.script = script
        self.now = now
    }

    private var folder: URL { home.appending(path: "Claude") }

    func start() {
        guard folderWatch == nil else { return }
        // The hook does nothing unless this folder exists, so creating it is what turns the feature on.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let script, let current = try? Data(contentsOf: script) {
            try? current.write(to: home.appending(path: "claude-hook.sh"), options: .atomic)
        }
        watchFolder()
        refresh()
    }

    func stop() {
        guard folderWatch != nil else { return }
        folderWatch?.cancel()
        folderWatch = nil
        pendingRefresh?.cancel()
        pendingRefresh = nil
        expiry?.cancel()
        processWatches.values.forEach { $0.cancel() }
        processWatches = [:]
        try? FileManager.default.removeItem(at: folder)
        status = ClaudeStatus()
    }

    deinit {
        folderWatch?.cancel()
        processWatches.values.forEach { $0.cancel() }
    }

    // MARK: Watching

    private func watchFolder() {
        let descriptor = open(folder.path, O_EVTONLY | O_DIRECTORY)
        guard descriptor >= 0 else { return }
        let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        watch.setEventHandler { [weak self, unowned watch] in
            guard let self else { return }
            if watch.data.isDisjoint(with: [.delete, .rename, .revoke]) {
                self.refreshSoon()
            } else {
                // The folder itself was deleted or replaced, so make a new one.
                watch.cancel()
                self.folderWatch = nil
                self.start()
            }
        }
        watch.setCancelHandler { close(descriptor) }
        watch.resume()
        folderWatch = watch
    }

    /// Several events often arrive together, and a permission request can be answered automatically at once.
    /// A short pause keeps the pill from flashing through states nobody could act on.
    private func refreshSoon() {
        guard pendingRefresh == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Notices sessions that crash or are closed without saying goodbye.
    private func watchProcesses(_ wanted: Set<pid_t>) {
        for (process, watch) in processWatches where !wanted.contains(process) {
            watch.cancel()
            processWatches[process] = nil
        }
        for process in wanted where processWatches[process] == nil {
            let watch = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: .main)
            watch.setEventHandler { [weak self] in self?.refreshSoon() }
            watch.resume()
            processWatches[process] = watch
        }
    }

    // MARK: Reading

    private func refresh() {
        pendingRefresh = nil
        let now = now()
        let notes = readNotes(now: now)
        watchProcesses(Set(notes.map(\.process)))

        expiry?.cancel()
        if let date = ClaudeStatus.nextExpiry(of: notes, now: now, finishedFor: finishedFor) {
            let work = DispatchWorkItem { [weak self] in self?.refresh() }
            expiry = work
            // Wall-clock time, so that time asleep counts.
            DispatchQueue.main.asyncAfter(wallDeadline: .now() + date.timeIntervalSince(now) + 0.1, execute: work)
        }

        let new = ClaudeStatus(notes: notes, now: now, finishedFor: finishedFor)
        if new != status { status = new }
    }

    private func readNotes(now: Date) -> [ClaudeNote] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.prefix(Self.maxFiles).compactMap { name in
            let path = folder.appending(path: name).path
            guard let (contents, date) = Self.readSmallFile(path) else { return nil }
            if let note = ClaudeNote(name: name, contents: contents, date: date) {
                if Self.isRunning(note.process, since: date) { return note }
                unlink(path)
            } else if now.timeIntervalSince(date) > 60 {
                unlink(path) // A draft left behind by a hook that was killed.
            }
            return nil
        }
    }

    /// Refuses links, pipes and anything too big to be a note.
    private static func readSmallFile(_ path: String) -> (Data, Date)? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= ClaudeNote.maxLength else { return nil }
        var buffer = [UInt8](repeating: 0, count: ClaudeNote.maxLength)
        let count = read(descriptor, &buffer, buffer.count)
        guard count >= 0 else { return nil }
        let modified = info.st_mtimespec
        return (Data(buffer.prefix(count)), Date(timeIntervalSince1970: Double(modified.tv_sec) + Double(modified.tv_nsec) / 1e9))
    }

    /// Process ids are reused, so one that started after the note was written is a different program.
    private static func isRunning(_ process: pid_t, since date: Date) -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, process]
        guard sysctl(&query, UInt32(query.count), &info, &size, nil, 0) == 0, size > 0 else { return false }
        let started = info.kp_proc.p_starttime
        return Double(started.tv_sec) + Double(started.tv_usec) / 1e6 <= date.timeIntervalSince1970
    }
}
