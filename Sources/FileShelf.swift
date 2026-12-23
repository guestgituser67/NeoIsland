import Foundation

/// A file on the shelf. Only a bookmark is kept, which is macOS's way of remembering a file even
/// if it is renamed or moved. The file itself is never opened, copied or changed.
struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    fileprivate(set) var bookmark: Data
    /// Where the file was when last looked for.
    fileprivate(set) var url: URL
    /// Deleted, in the Trash, or on a disk that isn't connected.
    fileprivate(set) var isMissing = false
    /// Tells two files apart whatever they are called. Only valid until the Mac restarts.
    fileprivate var identity: NSObject?

    var name: String { url.lastPathComponent }
}

/// The files the user has put aside. Everything that touches a disk happens off the main thread,
/// because a network disk can take a long time to answer.
final class FileShelf: ObservableObject {
    /// Newest first.
    @Published private(set) var items: [ShelfItem] = []

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "NeoIsland.shelf", qos: .userInitiated)
    private var isRefreshing = false
    private static let key = "shelf"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.object(forKey: Self.key) as? [Data] ?? []
        items = saved.compactMap { bookmark in
            // The name comes from the bookmark itself, so launching never waits for a disk.
            guard let path = URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path else { return nil }
            return ShelfItem(id: UUID(), bookmark: bookmark, url: URL(fileURLWithPath: path))
        }
    }

    /// The files that can be dragged out or sent right now.
    var urls: [URL] { items.filter { !$0.isMissing }.map(\.url) }

    func add(_ urls: [URL]) {
        queue.async {
            let found = urls.compactMap(Self.reference)
            DispatchQueue.main.async { self.insert(found) }
        }
    }

    /// Takes a file off the shelf. This only forgets the reference.
    func remove(_ id: ShelfItem.ID) {
        items.removeAll { $0.id == id }
        save()
    }

    /// Empties the shelf. The files stay where they are.
    func removeAll() {
        items = []
        save()
    }

    /// Finds files that were renamed, moved, deleted or whose disk came back.
    func refresh() {
        guard !isRefreshing, !items.isEmpty else { return }
        isRefreshing = true
        let current = items
        queue.async {
            let updated = current.map(Self.locate)
            DispatchQueue.main.async {
                self.isRefreshing = false
                self.apply(updated)
            }
        }
    }

    // MARK: Main thread

    private func insert(_ found: [ShelfItem]) {
        var result = items
        for new in found.reversed() {
            // The same path counts too: many apps save by replacing the file with a new one.
            result.removeAll { $0.url == new.url || ($0.identity != nil && $0.identity == new.identity) }
            result.insert(new, at: 0)
        }
        guard result != items else { return }
        items = result
        save()
    }

    /// Items may have been added or removed while looking, so update only those still here.
    private func apply(_ updated: [ShelfItem]) {
        let byID = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        let result = items.map { byID[$0.id] ?? $0 }
        guard result != items else { return }
        let bookmarksChanged = result.map(\.bookmark) != items.map(\.bookmark)
        items = result
        if bookmarksChanged { save() }
    }

    private func save() { defaults.set(items.map(\.bookmark), forKey: Self.key) }

    // MARK: Background

    private static func reference(to url: URL) -> ShelfItem? {
        bookmark(for: url).map { locate(ShelfItem(id: UUID(), bookmark: $0, url: url)) }
    }

    private static func locate(_ item: ShelfItem) -> ShelfItem {
        var item = item
        var isStale = false
        // Without these options, looking for a file could connect a disk or show a login window.
        let url = try? URL(resolvingBookmarkData: item.bookmark, options: [.withoutUI, .withoutMounting],
                           relativeTo: nil, bookmarkDataIsStale: &isStale)
        guard let url, !isInTrash(url) else {
            item.isMissing = true
            return item
        }
        item.isMissing = false
        item.url = url
        item.identity = try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject
        if isStale, let fresh = bookmark(for: url) { item.bookmark = fresh }
        return item
    }

    private static func bookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: .withoutImplicitSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func isInTrash(_ url: URL) -> Bool {
        // Other disks keep theirs in a folder called .Trashes.
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
}
