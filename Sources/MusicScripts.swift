import Foundation

enum MusicApp: String, CaseIterable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var name: String { self == .music ? "Music" : "Spotify" }

    /// What each app broadcasts when playback changes. Used only as a hint to look again;
    /// the actual details always come from AppleScript.
    var changeNotification: Notification.Name {
        Notification.Name(self == .music ? "com.apple.Music.playerInfo" : "com.spotify.client.PlaybackStateChanged")
    }
}

struct Track: Equatable {
    var app: MusicApp
    var id: String
    var title: String
    var artist: String
    var isPlaying: Bool
    /// Spotify gives a web address for its artwork; Music gives the picture itself.
    var artworkURL: URL?
}

/// The AppleScript sent to the music apps, and how the replies are read.
/// Every script checks that the app is running first, because telling a closed app to do
/// something would launch it.
enum MusicScripts {
    enum Command: String { case playPause = "playpause", next = "next track", previous = "previous track" }

    private static let separator: Character = "\u{1F}"

    static func state(_ app: MusicApp) -> String {
        let details = app == .music
            ? "(persistent ID of t) & d & (name of t) & d & (artist of t)"
            : "(id of t) & d & (name of t) & d & (artist of t) & d & (artwork url of t)"
        return ifRunning(app, """
            if player state is stopped then return ""
            set p to "playing"
            if player state is paused then set p to "paused"
            set d to character id 31
            set t to current track
            return p & d & \(details)
            """)
    }

    static func command(_ command: Command, _ app: MusicApp) -> String { ifRunning(app, command.rawValue) }

    static let musicArtwork = ifRunning(.music, "return raw data of artwork 1 of current track")

    private static func ifRunning(_ app: MusicApp, _ body: String) -> String {
        """
        if application id "\(app.rawValue)" is running then
        tell application id "\(app.rawValue)"
        \(body)
        end tell
        end if
        """
    }

    /// nil means nothing is playing or paused.
    static func parseState(_ reply: String, app: MusicApp) -> Track? {
        let parts = reply.trimmingCharacters(in: .newlines).split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4, !parts[2].isEmpty else { return nil }
        let url = parts.count > 4 ? URL(string: parts[4]) : nil
        return Track(app: app, id: parts[1], title: parts[2], artist: parts[3], isPlaying: parts[0] == "playing",
                     artworkURL: url?.scheme == "https" ? url : nil)
    }

    /// AppleScript prints binary data as «data XXXX0123ABCD…», where XXXX is a type code.
    static func parseData(_ reply: String) -> Data? {
        guard let start = reply.range(of: "«data "), let end = reply.range(of: "»", range: start.upperBound..<reply.endIndex) else { return nil }
        let hex = Array(reply[start.upperBound..<end.lowerBound].utf8.dropFirst(4))
        guard !hex.isEmpty, hex.count % 2 == 0 else { return nil }
        func nibble(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var data = Data(capacity: hex.count / 2)
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let high = nibble(hex[i]), let low = nibble(hex[i + 1]) else { return nil }
            data.append(high << 4 | low)
        }
        return data
    }
}

/// Runs AppleScript in Apple's own `osascript` tool, off the main thread and with a time
/// limit, so a stuck music app can never freeze the island.
enum ScriptRunner {
    enum Failure: Error, Equatable { case notPermitted, failed(String) }

    static func run(_ script: String, timeout: TimeInterval = 5) -> Result<String, Failure> {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return .failure(.failed(error.localizedDescription)) }

        let limit = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        limit.cancel()

        if process.terminationStatus == 0 { return .success(String(decoding: data, as: UTF8.self)) }
        return .failure(message.contains("-1743") ? .notPermitted : .failed(message))
    }
}
