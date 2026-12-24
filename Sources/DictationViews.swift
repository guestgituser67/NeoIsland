import SwiftUI

/// Bars that follow the voice. They step ten times a second instead of animating, which keeps
/// the processor nearly idle.
struct WaveformView: View {
    @ObservedObject var waveform: Waveform
    let isLive: Bool

    var body: some View {
        HStack(spacing: 3) {
            ForEach(waveform.bars.indices, id: \.self) { index in
                Capsule().frame(width: 3, height: 3 + CGFloat(waveform.bars[index]) * 21)
            }
        }
        .foregroundStyle(isLive ? .white : .gray)
        .frame(height: 24)
        .accessibilityHidden(true)
    }
}

/// Starts dictation from the open pill.
struct MicButton: View {
    let dictation: DictationController

    var body: some View {
        Button { dictation.toggle() } label: { Image(systemName: "mic.fill") }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel("Start dictation")
    }
}

/// What the pill turns into while listening: waveform, live text and controls.
struct DictationView: View {
    let dictation: DictationController
    @ObservedObject var session: DictationSession

    private var isLive: Bool { session.phase == .listening }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isLive ? .red : .gray)
                    .accessibilityLabel(isLive ? "Microphone on" : "Microphone off")
                WaveformView(waveform: session.waveform, isLive: isLive)
                Spacer(minLength: 0)
                Button { session.cancel() } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel dictation")
                Button { dictation.toggle() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(IslandButtonStyle(fill: .red.opacity(0.85)))
                    .disabled(!isLive)
                    .accessibilityLabel("Stop and insert text")
            }
            .frame(height: 28)
            words
        }
        .buttonStyle(IslandButtonStyle())
    }

    /// Two lines. Longer text is anchored to the bottom, so the newest words are always in view.
    private var words: some View {
        Text(session.text.isEmpty ? placeholder : session.text)
            .font(.system(size: 12))
            .foregroundStyle(session.text.isEmpty ? .gray : .white)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: 30, alignment: .bottom)
            .clipped()
            // Clipping only hides the older lines. They would still cover the buttons and take their clicks.
            .allowsHitTesting(false)
    }

    private var placeholder: String {
        switch session.phase {
        case .preparing: return "Getting ready…"
        case .listening: return "Listening…"
        default: return ""
        }
    }
}

/// Says why text was copied instead of inserted, or why dictation couldn't run.
struct DictationMessageView: View {
    let session: DictationSession
    let message: DictationMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.symbol).foregroundStyle(message.isWarning ? .orange : .white)
            VStack(alignment: .leading, spacing: 1) {
                Text(message.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(message.detail).font(.system(size: 11)).foregroundStyle(.gray)
            }
            .lineLimit(1)
            Spacer()
            if let pane = message.pane {
                Button {
                    if pane == .accessibility { DictationController.requestAccessibility() } else { DictationController.openSettings(for: pane) }
                    session.dismissMessage()
                } label: { Text(pane == .accessibility ? "Allow" : "Settings").padding(.horizontal, 12) }
                    .buttonStyle(IslandButtonStyle())
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
    }
}

struct DictationMessage: Equatable {
    var title: String
    var detail: String
    var symbol = "doc.on.clipboard"
    var isWarning = false
    var pane: DictationController.PrivacyPane?

    /// Returns nil for the phases that aren't messages.
    init?(_ phase: DictationSession.Phase) {
        switch phase {
        case .idle, .preparing, .listening, .finishing, .inserting: return nil
        case .copied(let reason):
            title = "Text Copied"
            switch reason {
            case .needsPermission: (detail, pane) = ("Allow NeoIsland to insert it", .accessibility)
            case .passwordField: detail = "Password fields are never filled in"
            case .cursorMoved: detail = "The cursor moved, so press ⌘V"
            case .unknownField: detail = "No text field found, so press ⌘V"
            case .clipboardUnreadable, .pasteIgnored: detail = "It couldn't be inserted, so press ⌘V"
            }
        case .failed(let problem):
            symbol = "mic.slash.fill"
            isWarning = true
            switch problem {
            case .needsNewerMacOS: (title, detail) = ("Dictation Unavailable", "It needs macOS 26 or later")
            case .microphoneDenied: (title, detail, pane) = ("No Microphone Access", "Turn it on for NeoIsland", .microphone)
            case .noMicrophone: (title, detail) = ("No Microphone", "Connect one and try again")
            case .interrupted: (title, detail) = ("Dictation Stopped", "Something went wrong. Try again")
            case .unsupportedLanguage(let name): (title, detail) = ("Dictation Unavailable", "macOS can't do \(name) on this Mac")
            case .missingModel(let name): (title, detail) = ("Dictation Unavailable", "The \(name) model isn't on this Mac")
            }
        }
    }
}
