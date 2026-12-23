import SwiftUI

extension ClaudeState {
    var symbol: String {
        switch self {
        case .waiting: return "questionmark.bubble.fill"
        case .working: return "ellipsis.bubble.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .finished: return "checkmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .waiting: return .yellow
        case .working: return .white
        case .failed: return .red
        case .finished: return .green
        }
    }

    /// For the small pill.
    var shortTitle: String {
        switch self {
        case .waiting: return "Your turn"
        case .working: return "Working"
        case .failed: return "Stopped"
        case .finished: return "Finished"
        }
    }
}

extension ClaudeStatus {
    /// Sessions are only counted, never named, because NeoIsland doesn't know what they are about.
    var title: String? {
        guard let state = mostUrgent, let count = counts[state] else { return nil }
        let several = count > 1 ? " in \(count) sessions" : ""
        switch state {
        case .waiting: return "Claude is waiting for you" + several
        case .working: return "Claude is working" + several
        case .failed: return "Claude hit an error" + several
        case .finished: return "Claude finished" + several
        }
    }

    /// What the next most urgent sessions are doing, such as "2 working".
    var others: String? {
        ClaudeState.allCases.filter { counts[$0] != nil }.dropFirst().first.map { "\(counts[$0]!) \($0.rawValue)" }
    }
}

/// One line of the open pill.
struct ClaudeRow: View {
    @ObservedObject var claude: ClaudeMonitor

    var body: some View {
        let status = claude.status
        HStack(spacing: 8) {
            if let state = status.mostUrgent, let title = status.title {
                Image(systemName: state.symbol).foregroundStyle(state.tint).frame(width: 18)
                Text(title).fontWeight(.semibold).foregroundStyle(.white)
            }
            Spacer()
            if let others = status.others { Text(others).monospacedDigit().foregroundStyle(.gray) }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
