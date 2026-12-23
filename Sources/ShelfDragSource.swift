import AppKit
import SwiftUI

/// An invisible layer over a shelf tile that lets its files be dragged out.
///
/// AppKit rather than SwiftUI's `onDrag`, because only here can we rule out "move": on one disk
/// Finder moves a dragged file unless the source forbids it.
struct ShelfDragSource: NSViewRepresentable {
    let urls: [URL]
    let onMove: () -> Void

    func makeNSView(context: Context) -> ShelfDragSourceView { ShelfDragSourceView() }

    func updateNSView(_ view: ShelfDragSourceView, context: Context) {
        view.urls = urls
        view.onMove = onMove
    }
}

final class ShelfDragSourceView: NSView, NSDraggingSource {
    var urls: [URL] = []
    /// Called as the drag moves, because the island gets no mouse events meanwhile.
    var onMove: (() -> Void)?
    private var pressedAt: CGPoint?

    /// Lets a drag start without clicking first, although the panel never has focus.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { pressedAt = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressedAt, !urls.isEmpty,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3 else { return }
        pressedAt = nil
        let session = beginDraggingSession(with: draggingItems(), event: event, source: self)
        session.draggingFormation = urls.count > 1 ? .stack : .none
    }

    func draggingItems() -> [NSDraggingItem] {
        urls.map { url in
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            item.setDraggingFrame(CGRect(x: bounds.midX - 16, y: bounds.midY - 16, width: 32, height: 32), contents: icon)
            return item
        }
    }

    /// Copy only, so nothing can move the original or put it in the Trash. Modifier keys can narrow
    /// this but never widen it. Nothing inside the app takes these files, so a drag that comes
    /// back to the shelf just slides home.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { onMove?() }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { onMove?() }
}
