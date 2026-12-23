import Foundation

/// A link that joins a Zoom, Google Meet or Teams call. An event can come from anyone, so a link
/// only counts if it is https and leads to the service's own address.
struct MeetingLink: Equatable {
    enum Service: String { case zoom = "Zoom", meet = "Google Meet", teams = "Teams" }

    let service: Service
    let url: URL

    init?(_ text: String) {
        guard text.utf8.count <= 2048, let parts = URLComponents(string: text), let url = parts.url,
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let host = parts.host?.lowercased() else { return nil }
        let folders = parts.path.split(separator: "/").map { $0.lowercased() }

        switch host {
        case "meet.google.com":
            guard let code = folders.first,
                  code == "lookup" || code.range(of: "^[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) != nil else { return nil }
            service = .meet
        case "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft",
             "teams.microsoft.us", "gov.teams.microsoft.us", "dod.teams.microsoft.us":
            guard folders.count >= 2, folders[0] == "meet" || (folders[0] == "l" && ["meetup-join", "meet"].contains(folders[1])) else { return nil }
            service = .teams
        case _ where ["zoom.us", "zoomgov.com"].contains { host == $0 || host.hasSuffix("." + $0) }:
            guard folders.count >= 2, ["j", "w", "my", "wc"].contains(folders[0]) else { return nil }
            service = .zoom
        default:
            return nil
        }
        self.url = url
    }

    /// The first joining link in some text, which may be a bare link, a paragraph or HTML.
    static func first(in text: String) -> MeetingLink? {
        var rest = Substring(text)
        while let start = rest.range(of: "https://", options: .caseInsensitive) {
            let end = rest[start.upperBound...].firstIndex { $0.isWhitespace || "<>\"'`\\|{}[]()".contains($0) } ?? rest.endIndex
            var link = String(rest[start.lowerBound..<end]).replacingOccurrences(of: "&amp;", with: "&")
            while let last = link.last, ".,;:!?*".contains(last) { link.removeLast() }
            if let found = MeetingLink(link) ?? unwrap(link).flatMap(MeetingLink.init) { return found }
            rest = rest[end...]
        }
        return nil
    }

    /// Outlook and Google wrap links in their own redirect pages. The real address inside is
    /// checked like any other, and is the one that gets opened.
    private static func unwrap(_ link: String) -> String? {
        guard let parts = URLComponents(string: link), let host = parts.host?.lowercased() else { return nil }
        let name: String
        if host.hasSuffix(".safelinks.protection.outlook.com") { name = "url" }
        else if host == "www.google.com", parts.path == "/url" { name = "q" }
        else { return nil }
        return parts.queryItems?.first { $0.name == name }?.value
    }
}
