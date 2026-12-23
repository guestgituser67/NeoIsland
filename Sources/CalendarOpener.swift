import AppKit

/// Shows an event in Google Calendar: in its web app if one is installed, otherwise in the browser.
enum CalendarOpener {
    static func open(_ event: CalendarEvent, from feed: URL?) {
        let page = page(for: event, from: feed)
        let workspace = NSWorkspace.shared
        guard let app = installedWebApp(), !opensLinks(app) else { workspace.open(page); return }
        workspace.openApplication(at: app.url, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { workspace.open(page) } }
        }
    }

    /// Since macOS 15, a link to a website with a Safari web app opens in that app by itself.
    /// Chrome's web apps ignore any address given to them, so those can only be brought forward.
    private static func opensLinks(_ app: WebApp) -> Bool {
        if #available(macOS 15, *) { return app.kind == .safari }
        return false
    }

    // MARK: The page

    /// The event itself when we can tell its Google id, otherwise its day.
    static func page(for event: CalendarEvent, from feed: URL?, calendar: Calendar = .current) -> URL {
        if let feed, let id = CalendarFeed.googleCalendarID(feed), event.uid.hasSuffix("@google.com") {
            // Google doesn't document this, but its own links have long been the event's id and the
            // calendar's id, separated by a space, in Base64.
            let instance = event.instance.map { "_" + $0 } ?? ""
            let code = Data("\(event.uid.dropLast("@google.com".count))\(instance) \(shortened(id))".utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            return URL(string: "https://calendar.google.com/calendar/event?eid=\(code)")!
        }
        let day = calendar.dateComponents([.year, .month, .day], from: event.start)
        return URL(string: "https://calendar.google.com/calendar/r/day/\(day.year!)/\(day.month!)/\(day.day!)")!
    }

    private static func shortened(_ id: String) -> String {
        for (long, short) in ["@gmail.com": "@m", "@group.calendar.google.com": "@g", "@group.v.calendar.google.com": "@v"] where id.hasSuffix(long) {
            return id.dropLast(long.count) + short
        }
        return id
    }

    // MARK: The app

    struct WebApp: Equatable {
        enum Kind { case safari, chrome }
        var url: URL
        var kind: Kind
    }

    /// Web apps live in ~/Applications; Chrome and its relatives use a folder inside it.
    static func installedWebApp(in folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")) -> WebApp? {
        func contents(_ folder: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                .sorted { $0.path < $1.path }
        }
        let top = contents(folder)
        let apps = top + top.filter { $0.lastPathComponent.contains(" Apps") && $0.pathExtension != "app" }.flatMap(contents)
        let found = apps.filter { $0.pathExtension == "app" }.compactMap { app in
            NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
                .flatMap { kind(ofApp: $0 as? [String: Any] ?? [:]) }.map { WebApp(url: app, kind: $0) }
        }
        return found.first { $0.kind == .safari } ?? found.first // Safari's can show the event itself.
    }

    /// Goes by the address the app opens, because its name can be changed or translated.
    static func kind(ofApp info: [String: Any]) -> WebApp.Kind? {
        func isGoogleCalendar(_ address: Any?) -> Bool {
            guard let url = (address as? String).flatMap(URL.init), url.scheme == "https" else { return false }
            return url.host == "calendar.google.com"
        }
        if isGoogleCalendar(info["CrAppModeShortcutURL"]) { return .chrome }
        guard (info["CFBundleIdentifier"] as? String)?.hasPrefix("com.apple.Safari.WebApp.") == true else { return nil }
        return isGoogleCalendar((info["Manifest"] as? [String: Any])?["start_url"]) ? .safari : nil
    }
}
