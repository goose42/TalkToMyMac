import Foundation

public struct SearchSource: Sendable {
    public let title: String
    public let url: URL
    public var snippet: String
}

public enum SearchError: LocalizedError {
    case credentials, rateLimit, unavailable, empty, timeout, malformed

    public var errorDescription: String? {
        switch self {
        case .credentials: "Check the TinyFish API key in Settings → Commands."
        case .rateLimit: "TinyFish reached its request limit. Try again later."
        case .unavailable: "Couldn’t reach TinyFish. Check your connection and try again."
        case .empty: "No results found. Try rephrasing the question."
        case .timeout: "TinyFish took too long to respond. Try again."
        case .malformed: "TinyFish returned an unreadable response."
        }
    }
}

public protocol WebSearchProvider: Sendable {
    func search(_ question: String) async throws -> [SearchSource]
}

public struct TinyFishSearchProvider: WebSearchProvider {
    private let apiKey: String
    private let session: URLSession

    public init(apiKey: String, session: URLSession = URLSession(configuration: .ephemeral)) {
        self.apiKey = apiKey
        self.session = session
    }

    private struct Response: Decodable {
        struct Hit: Decodable {
            let title, url, snippet, text: String?
        }
        let results: [Hit]
    }

    static func parse(_ data: Data) throws -> [SearchSource] {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw SearchError.malformed }
        var seen = Set<URL>()
        var sources = [SearchSource]()
        for hit in response.results {
            guard let raw = hit.url, let url = URL(string: raw),
                  ["https", "http"].contains(url.scheme?.lowercased()),
                  let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
                  seen.insert(url).inserted else { continue }
            sources.append(SearchSource(title: hit.title ?? host, url: url, snippet: hit.snippet ?? ""))
            if sources.count == 5 { break }
        }
        guard !sources.isEmpty else { throw SearchError.empty }
        return sources
    }

    private func request(_ url: URL, body: Data? = nil) async throws -> Data {
        guard !apiKey.isEmpty else { throw SearchError.credentials }
        try Task.checkCancellation()
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        do {
            let (data, response) = try await session.data(for: request, delegate: NoRedirect())
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200..<300: return data
            case 401, 403: throw SearchError.credentials
            case 429: throw SearchError.rateLimit
            default: throw SearchError.unavailable
            }
        } catch let error as URLError {
            try Task.checkCancellation()
            throw error.code == .timedOut ? SearchError.timeout : SearchError.unavailable
        }
    }

    // Keep the key on the original TinyFish host.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public func search(_ question: String) async throws -> [SearchSource] {
        var components = URLComponents(string: "https://api.search.tinyfish.ai")!
        components.queryItems = [URLQueryItem(name: "query", value: question)]
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var sources = try Self.parse(await request(components.url!))

        // Short snippets may be just navigation text. Enrichment is best effort.
        if sources.prefix(3).reduce(0, { $0 + $1.snippet.count }) < 300 {
            let urls = sources.prefix(3).map { $0.url.absoluteString }
            let body = try JSONEncoder().encode(["urls": urls])
            if let data = try? await request(URL(string: "https://api.fetch.tinyfish.ai")!, body: body),
               let pages = try? JSONDecoder().decode(Response.self, from: data) {
                for index in sources.indices.prefix(3) {
                    let page = pages.results.first { $0.url == sources[index].url.absoluteString }
                    if let text = page?.text, !text.isEmpty {
                        sources[index].snippet += "\n" + text.prefix(4000)
                    }
                }
            }
        }
        try Task.checkCancellation()
        return sources
    }
}
