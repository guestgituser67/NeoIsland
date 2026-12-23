import AppKit

/// What someone is dragging over the pill.
enum FileDrag: Equatable {
    case files(Int)
    /// Photos, Mail and browsers often drag something that has no file yet and offer to write one.
    /// The shelf keeps references, never copies, so there is nothing for it to keep.
    case unsaved

    static let types = [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    init(_ pasteboard: NSPasteboard) {
        let count = Self.urls(on: pasteboard).count
        self = count > 0 ? .files(count) : .unsaved
    }

    static func urls(on pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }.filter { (try? $0.checkResourceIsReachable()) == true }
    }
}

/// Reports files being dragged over its window as well as mouse movement. Both of the island's
/// windows use it: a drag arrives over the small one and carries on over the large one.
final class ShelfDropView: MouseTrackingView {
    /// nil when the drag leaves this window or ends.
    var onFileDrag: ((FileDrag?) -> Void)?
    /// Whether a point on the screen is somewhere a file may be dropped.
    var acceptsDrop: ((CGPoint) -> Bool)?
    var onDrop: (([URL]) -> Void)?

    private var drag: (number: Int, kind: FileDrag)?

    var isOn = false {
        didSet {
            guard isOn != oldValue else { return }
            isOn ? registerForDraggedTypes(FileDrag.types) : unregisterDraggedTypes()
        }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        // Something from the shelf itself is already on it.
        guard sender.draggingSource == nil else { return [] }
        // The contents can't change during a drag, so look only once.
        if drag?.number != sender.draggingSequenceNumber {
            drag = (sender.draggingSequenceNumber, FileDrag(sender.draggingPasteboard))
        }
        guard let kind = drag?.kind else { return [] }
        onFileDrag?(kind)
        guard kind != .unsaved, let window, acceptsDrop?(window.convertPoint(toScreen: sender.draggingLocation)) == true else { return [] }
        // Never answer "move" or "delete": the app the file came from may then remove the original.
        return [.link, .copy].first(where: sender.draggingSourceOperationMask.contains) ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { finish() }
    override func draggingEnded(_ sender: any NSDraggingInfo) { finish() }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = FileDrag.urls(on: sender.draggingPasteboard)
        guard sender.draggingSource == nil, !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }

    private func finish() {
        guard drag != nil else { return }
        drag = nil
        onFileDrag?(nil)
    }
}
