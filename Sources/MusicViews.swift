import SwiftUI

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat

    var body: some View {
        ZStack {
            Color.white.opacity(0.14)
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.45)).foregroundStyle(.gray)
            }
        }
        .frame(width: size, height: size)
        .animation(.easeInOut(duration: 0.25), value: image)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct MusicRow: View {
    @ObservedObject var music: MusicController

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(image: music.artwork, size: 44)
            switch music.status {
            case .track(let track):
                text(track.title, track.artist.isEmpty ? track.app.name : track.artist)
                Button { music.send(.previous) } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Previous track")
                Button { music.send(.playPause) } label: {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .animation(.snappy(duration: 0.2), value: track.isPlaying)
                }
                    .accessibilityLabel(track.isPlaying ? "Pause" : "Play")
                Button { music.send(.next) } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Next track")
            case .noAppOpen:
                text("No music playing", "Open Music or Spotify")
            case .nothingPlaying(let app):
                text("No music playing", "\(app.name) is open")
            case .needsPermission(let app):
                text("\(app.name) is open", "Let NeoIsland show and control it?")
                wideButton("Connect") { music.requestPermission(for: app) }
            case .denied(let app):
                text("No access to \(app.name)", "Turn it on under Automation")
                wideButton("Settings") { MusicController.openPrivacySettings() }
            }
        }
        .buttonStyle(IslandButtonStyle())
    }

    private func text(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            Text(detail).font(.system(size: 12)).foregroundStyle(.gray)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).padding(.horizontal, 12) }
    }
}
