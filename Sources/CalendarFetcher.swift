import Foundation

/// What went wrong with a calendar, in words that never include its link: anyone who has the link
/// can read the calendar.
enum CalendarProblem: Error, Equatable {
    case badLink, missingLink, offline, timedOut, unreachable, notSecure, notFound, noAccess, tooLarge, notACalendar
    case server(Int)

    var message: String {
        switch self {
        case .badLink: return "Use a link that starts with https:// or webcal://"
        case .missingLink: return "The link is missing. Remove this calendar and add it again"
        case .offline: return "You're offline"
        case .timedOut: return "The calendar took too long to answer"
        case .unreachable: return "Couldn't reach the calendar"
        case .notSecure: return "The calendar has no secure connection"
        case .notFound: return "There's no calendar at this link any more"
        case .noAccess: return "This link isn't allowed to read the calendar"
        case .tooLarge: return "The calendar is too large"
        case .notACalendar: return "This link isn't an iCal calendar"
        case .server(let code): return "The calendar's website has a problem (\(code))"
        }
    }

    init(_ error: Error) {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: self = .offline
        case .timedOut: self = .timedOut
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired,
             .appTransportSecurityRequiresSecureConnection: self = .notSecure
        case .unsupportedURL, .badURL: self = .badLink
        default: self = .unreachable
        }
    }
}

/// Downloads calendars. Nothing is written to disk, no cookies are kept, and only https is used.
final class CalendarFetcher {
    static let maxBytes = 20_000_000
    private static let maxRedirects = 5

    private final class Download {
        let finish: (Result<Data, CalendarProblem>) -> Void
        var data = Data()
        var problem: CalendarProblem?
        var redirects = 0
        init(finish: @escaping (Result<Data, CalendarProblem>) -> Void) { self.finish = finish }
    }

    private var downloads: [Int: Download] = [:] // Only used on `queue`.
    private let queue = OperationQueue()
    private let maxBytes: Int
    private let session: URLSession

    /// `protocols` lets tests answer in place of the internet.
    init(protocols: [AnyClass] = [], maxBytes: Int = CalendarFetcher.maxBytes) {
        self.maxBytes = maxBytes
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = protocols + (configuration.protocolClasses ?? [])
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.httpAdditionalHeaders = ["Accept": "text/calendar, */*;q=0.1", "User-Agent": "NeoIsland"]
        // The session keeps its delegate alive until it is invalidated, so hand it a go-between.
        let relay = Relay()
        session = URLSession(configuration: configuration, delegate: relay, delegateQueue: queue)
        relay.owner = self
    }

    deinit { session.invalidateAndCancel() }

    /// Turns what someone pasted into the https address to fetch.
    static func address(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>\"")))
        guard var parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
              ["https", "webcal", "webcals"].contains(scheme), parts.host?.isEmpty == false else { return nil }
        parts.scheme = "https"
        parts.fragment = nil
        return parts.url
    }

    /// Calls `finish` on a background queue.
    func fetch(_ address: URL, finish: @escaping (Result<Data, CalendarProblem>) -> Void) {
        queue.addOperation { [self] in
            guard address.scheme == "https" else { finish(.failure(.badLink)); return }
            let task = session.dataTask(with: address)
            downloads[task.taskIdentifier] = Download(finish: finish)
            task.resume()
        }
    }

    // MARK: Answers

    fileprivate func received(_ response: URLResponse, _ task: URLSessionTask) -> Bool {
        guard let download = downloads[task.taskIdentifier] else { return false }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: if response.expectedContentLength > Int64(maxBytes) { download.problem = .tooLarge }
        case 300..<400: download.problem = download.problem ?? .unreachable
        case 401, 403: download.problem = .noAccess
        case 404, 410: download.problem = .notFound
        default: download.problem = .server(code)
        }
        return download.problem == nil
    }

    fileprivate func received(_ data: Data, _ task: URLSessionTask) {
        guard let download = downloads[task.taskIdentifier], download.problem == nil else { return }
        // Counted after decompression, so a small file can't unpack into a huge one.
        guard download.data.count + data.count <= maxBytes else {
            download.problem = .tooLarge
            task.cancel()
            return
        }
        download.data.append(data)
    }

    /// Follows a redirect only to another https address.
    fileprivate func mayRedirect(to address: URL?, _ task: URLSessionTask) -> Bool {
        guard let download = downloads[task.taskIdentifier] else { return false }
        download.redirects += 1
        if address?.scheme?.lowercased() != "https" { download.problem = .notSecure }
        else if download.redirects > Self.maxRedirects { download.problem = .unreachable }
        return download.problem == nil
    }

    fileprivate func finished(_ task: URLSessionTask, _ error: Error?) {
        guard let download = downloads.removeValue(forKey: task.taskIdentifier) else { return }
        if let problem = download.problem ?? error.map(CalendarProblem.init) {
            download.finish(.failure(problem))
        } else {
            download.finish(.success(download.data))
        }
    }

    private final class Relay: NSObject, URLSessionDataDelegate {
        weak var owner: CalendarFetcher?

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(owner?.received(response, dataTask) == true ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            owner?.received(data, dataTask)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(owner?.mayRedirect(to: request.url, task) == true ? request : nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            owner?.finished(task, error)
        }
    }
}
