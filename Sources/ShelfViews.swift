import SwiftUI

/// The shelf's row in the open pill. Drag a tile out to use that file, or the first tile to take them all.
struct ShelfRow: View {
    @ObservedObject var shelf: FileShelf
    @ObservedObject var airDrop: AirDrop
    let onDragMove: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let problem = airDrop.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 4) {
                        if shelf.urls.count > 1 {
                            ShelfTile(name: "All \(shelf.urls.count)") {
                                Image(systemName: "square.stack.fill").font(.system(size: 18)).foregroundStyle(.white)
                            }
                            .overlay(ShelfDragSource(urls: shelf.urls, onMove: onDragMove))
                        }
                        ForEach(shelf.items) { tile($0) }
                    }
                }
            }
            Button { airDrop.send(shelf.urls) } label: {
                Image(systemName: "dot.radiowaves.left.and.right")
                    // A flat drawing. The usual layered one comes out black in pictures taken by the tests.
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .white)
            }
                .disabled(shelf.urls.isEmpty)
                .help("AirDrop these files")
                .accessibilityLabel("AirDrop these files")
            Button { shelf.removeAll() } label: { Text("Clear").padding(.horizontal, 10) }
                .help("Empty the shelf. Your files stay where they are.")
                .accessibilityLabel("Clear the shelf. Your files stay where they are.")
        }
        .buttonStyle(IslandButtonStyle())
    }

    private func tile(_ item: ShelfItem) -> some View {
        ShelfTile(name: item.name) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable()
                .saturation(item.isMissing ? 0 : 1)
        }
        .opacity(item.isMissing ? 0.4 : 1)
        .overlay(ShelfDragSource(urls: item.isMissing ? [] : [item.url], onMove: onDragMove))
        .help(item.isMissing ? "\(item.name) can't be found" : item.url.path)
        .overlay(alignment: .topTrailing) {
            Button { shelf.remove(item.id) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 12))
                    .symbolRenderingMode(.palette).foregroundStyle(.white, Color(white: 0.35))
                    .padding(2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .help("Take off the shelf. The file stays where it is.")
            .accessibilityLabel("Take \(item.name) off the shelf. The file stays where it is.")
        }
    }
}

private struct ShelfTile<Icon: View>: View {
    let name: String
    @ViewBuilder let icon: Icon

    var body: some View {
        VStack(spacing: 3) {
            icon.frame(width: 28, height: 28)
            Text(name).font(.system(size: 10)).foregroundStyle(.gray)
                .lineLimit(1).truncationMode(.middle)
        }
        .frame(width: 56, height: 44)
    }
}

/// Shown while a file is held over the pill.
struct FileDragView: View {
    let drag: FileDrag

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: drag == .unsaved ? "questionmark" : "tray.and.arrow.down.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(drag == .unsaved ? .gray : .white)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(detail).font(.system(size: 12)).foregroundStyle(.gray)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch drag {
        case .files(1): return "Drop to keep it handy"
        case .files(let count): return "Drop to keep \(count) items handy"
        case .unsaved: return "This isn't a saved file yet"
        }
    }

    private var detail: String {
        switch drag {
        case .files(1): return "The original stays where it is"
        case .files: return "The originals stay where they are"
        case .unsaved: return "Save it to a folder first, then drag it here"
        }
    }
}
