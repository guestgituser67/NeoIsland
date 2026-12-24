import Foundation

/// What a Claude Code conversation is doing, most urgent first.
enum ClaudeState: String, CaseIterable {
    case waiting, working, failed, finished

    /// How long a state is believed without news. "Finished" is only worth showing for a while, and work
    /// that has gone quiet for this long has almost certainly been abandoned without an event saying so.
    var lifetime: TimeInterval {
        switch self {
        case .waiting: return 12 * 3600
        case .working: return 20 * 60
        case .failed: return 5 * 60
        case .finished: return TimeInterval(Settings.defaultClaudeFinishedSeconds) // Can be changed in Settings.
        }
    }
}

/// One file left by claude-hook.sh. Any program could write there, so anything unexpected is refused.
struct ClaudeNote: Equatable {
    static let maxLength = 32

    var session: String
    /// nil for the main conversation. A subagent has its own file, so one that is waiting for permission
    /// isn't hidden by another that is still working.
    var agent: String?
    var state: ClaudeState
    /// The Claude Code process, so a crashed or closed session can be noticed.
    var process: pid_t
    var date: Date
}

extension ClaudeNote {
    /// The file is named `<session>` or `<session>.<agent>` and contains `<state> <process id>`.
    init?(name: String, contents: Data, date: Date) {
        let names = name.split(separator: ".", omittingEmptySubsequences: false)
        let words = String(decoding: contents, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard names.count <= 2, names.allSatisfy(Self.isPlainID), contents.count <= Self.maxLength, words.count == 2,
              let state = ClaudeState(rawValue: String(words[0])), let process = pid_t(words[1]), process > 1 else { return nil }
        self.init(session: String(names[0]), agent: names.count == 2 ? String(names[1]) : nil,
                  state: state, process: process, date: date)
    }

    private static func isPlainID(_ id: Substring) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { byte in
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "@"): return true
            default: return false
            }
        }
    }
}

/// How many conversations are in each state.
struct ClaudeStatus: Equatable {
    private(set) var counts: [ClaudeState: Int] = [:]

    var mostUrgent: ClaudeState? { ClaudeState.allCases.first { counts[$0] != nil } }

    init() {}

    init(notes: [ClaudeNote], now: Date, finishedFor: TimeInterval = ClaudeState.finished.lifetime) {
        let current = notes.filter { $0.isCurrent(at: now, finishedFor: finishedFor) }
        for conversation in Dictionary(grouping: current, by: \.session).values {
            let states = Set(conversation.map(\.state))
            counts[ClaudeState.allCases.first(where: states.contains)!, default: 0] += 1
        }
    }

    /// When the answer changes next if nothing else happens.
    static func nextExpiry(of notes: [ClaudeNote], now: Date, finishedFor: TimeInterval = ClaudeState.finished.lifetime) -> Date? {
        notes.filter { $0.isCurrent(at: now, finishedFor: finishedFor) }.map { $0.expiry(finishedFor: finishedFor) }.min()
    }
}

private extension ClaudeNote {
    func expiry(finishedFor: TimeInterval) -> Date { date.addingTimeInterval(state == .finished ? finishedFor : state.lifetime) }

    /// A date well in the future means the clock was changed, and would otherwise never expire.
    func isCurrent(at now: Date, finishedFor: TimeInterval) -> Bool {
        date <= now.addingTimeInterval(60) && now < expiry(finishedFor: finishedFor)
    }
}
