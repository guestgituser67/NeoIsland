import Foundation

/// What follows the name on one line of an iCalendar file: `NAME;PARAMETER=value:text`.
struct ICSProperty {
    let parameters: [String: [String]]
    let value: String

    /// Splits a line, minding that quoted parameter values may contain `:`, `;` and `,`.
    init?<Line: Collection>(line: Line) where Line.Element == UInt8 {
        var pieces: [[UInt8]] = [[]] // The name, then each PARAMETER=value.
        var isQuoted = false
        var index = line.startIndex
        while index != line.endIndex {
            let byte = line[index]
            if byte == UInt8(ascii: "\"") {
                isQuoted.toggle()
            } else if !isQuoted, byte == UInt8(ascii: ":") {
                break
            } else if !isQuoted, byte == UInt8(ascii: ";") {
                pieces.append([])
                index = line.index(after: index)
                continue
            }
            pieces[pieces.count - 1].append(byte)
            index = line.index(after: index)
        }
        guard index != line.endIndex, !pieces[0].isEmpty else { return nil }
        value = String(decoding: line[line.index(after: index)...], as: UTF8.self)

        var parameters: [String: [String]] = [:]
        for piece in pieces.dropFirst() {
            guard let equals = piece.firstIndex(of: UInt8(ascii: "=")) else { continue }
            let key = String(decoding: piece[..<equals], as: UTF8.self).uppercased()
            parameters[key, default: []] += Self.splitList(String(decoding: piece[(equals + 1)...], as: UTF8.self))
        }
        self.parameters = parameters
    }

    func parameter(_ name: String) -> String? { parameters[name]?.first }

    /// The value with `\n`, `\,`, `\;` and `\\` undone.
    var text: String {
        guard value.contains("\\") else { return value }
        var result = ""
        var isEscaped = false
        for character in value {
            if isEscaped {
                result.append(character == "n" || character == "N" ? "\n" : character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else {
                result.append(character)
            }
        }
        return result
    }

    /// Splits at commas outside quotes, and drops the quotes.
    private static func splitList(_ text: String) -> [String] {
        var parts = [""]
        var isQuoted = false
        for character in text {
            if character == "\"" { isQuoted.toggle() }
            else if character == ",", !isQuoted { parts.append("") }
            else { parts[parts.count - 1].append(character) }
        }
        return parts
    }
}

/// A `BEGIN:X … END:X` block. Lines are kept as ranges into the file and only decoded when asked
/// for, because a feed can hold years of events and we need a few of them.
final class ICSComponent {
    let name: String
    fileprivate(set) var children: [ICSComponent] = []
    fileprivate var lines: [(name: String, range: Range<Int>)] = []
    fileprivate let bytes: [UInt8]

    fileprivate init(name: String, bytes: [UInt8]) {
        self.name = name
        self.bytes = bytes
    }

    func all(_ name: String) -> [ICSProperty] {
        lines.filter { $0.name == name }.compactMap { ICSProperty(line: bytes[$0.range]) }
    }

    func first(_ name: String) -> ICSProperty? {
        lines.first { $0.name == name }.flatMap { ICSProperty(line: bytes[$0.range]) }
    }

    func text(_ name: String) -> String? {
        first(name)?.text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

enum ICSParser {
    enum Failure: Error { case notACalendar }

    /// Everything else, such as alarms and to-dos, is skipped with whatever is inside it.
    private static let wanted: Set<String> = ["VCALENDAR", "VEVENT", "VTIMEZONE", "STANDARD", "DAYLIGHT"]

    /// The calendars in a file. A file that stops halfway is refused, so that a dropped
    /// connection can't make events disappear.
    static func parse(_ data: Data) throws -> [ICSComponent] {
        let (bytes, lines) = unfold(data)
        var calendars: [ICSComponent] = []
        var open: [ICSComponent] = []
        var skipping: (name: String, depth: Int)?

        for range in lines {
            let line = bytes[range]
            guard let nameEnd = line.firstIndex(where: { $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: ";") }) else { continue }
            let name = String(decoding: line[..<nameEnd], as: UTF8.self).uppercased()
            guard name == "BEGIN" || name == "END" else {
                if skipping == nil { open.last?.lines.append((name, range)) }
                continue
            }
            let block = String(decoding: line[(nameEnd + 1)...], as: UTF8.self)
                .trimmingCharacters(in: .whitespaces).uppercased()

            if let current = skipping {
                guard block == current.name else { continue }
                let depth = current.depth + (name == "BEGIN" ? 1 : -1)
                skipping = depth == 0 ? nil : (block, depth)
            } else if name == "BEGIN" {
                // A calendar's blocks are at most three deep; more is a mistake or a trick.
                guard wanted.contains(block), open.count < 3, open.isEmpty == (block == "VCALENDAR") else {
                    if !open.isEmpty { skipping = (block, 1) }
                    continue
                }
                let component = ICSComponent(name: block, bytes: bytes)
                open.last?.children.append(component)
                open.append(component)
            } else if let position = open.lastIndex(where: { $0.name == block }) {
                if position == 0 { calendars.append(open[0]) }
                open.removeSubrange(position...)
            }
        }
        guard !calendars.isEmpty, open.isEmpty else { throw Failure.notACalendar }
        return calendars
    }

    /// Long lines are folded: a line break followed by a space or tab is not really there. This
    /// must be undone on bytes, because a fold may fall inside a multi-byte character.
    private static func unfold(_ data: Data) -> (bytes: [UInt8], lines: [Range<Int>]) {
        var bytes: [UInt8] = []
        var lines: [Range<Int>] = []
        bytes.reserveCapacity(data.count)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var index = raw.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 // Byte order mark
            var lineStart = 0
            while index <= raw.count {
                let isEnd = index == raw.count
                if !isEnd, raw[index] != UInt8(ascii: "\n") {
                    bytes.append(raw[index])
                    index += 1
                    continue
                }
                index += 1
                while bytes.count > lineStart, bytes.last == UInt8(ascii: "\r") { bytes.removeLast() }
                if index < raw.count, raw[index] == UInt8(ascii: " ") || raw[index] == UInt8(ascii: "\t") {
                    index += 1
                } else if bytes.count > lineStart {
                    lines.append(lineStart..<bytes.count)
                    lineStart = bytes.count
                }
            }
        }
        return (bytes, lines)
    }
}
