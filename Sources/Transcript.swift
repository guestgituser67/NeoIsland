import Foundation

struct TranscriptPart: Equatable {
    var text: String
    /// Final parts never change again. Others are replaced by the next part.
    var isFinal: Bool
}

/// The words recognised so far: settled phrases, then the one still being worked out.
struct Transcript: Equatable {
    private var settled = ""
    private var tentative = ""

    mutating func add(_ part: TranscriptPart) {
        if part.isFinal {
            settled = Self.join(settled, part.text)
            tentative = ""
        } else {
            tentative = part.text
        }
    }

    /// One line, because a line break pasted into Terminal would run what came before it.
    var text: String {
        Self.join(settled, tentative).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Phrases usually start with a space, but not always, so add one where it is missing.
    private static func join(_ first: String, _ second: String) -> String {
        guard let last = first.last, let next = second.first,
              !last.isWhitespace, !next.isWhitespace, !next.isPunctuation,
              !last.isWrittenWithoutSpaces, !next.isWrittenWithoutSpaces else { return first + second }
        return first + " " + second
    }
}

private extension Character {
    /// Chinese and Japanese, including their punctuation.
    var isWrittenWithoutSpaces: Bool {
        guard let value = unicodeScalars.first?.value else { return false }
        return (0x3000...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value) || (0xFF00...0xFFEF).contains(value)
    }
}
