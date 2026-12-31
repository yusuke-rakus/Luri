import Foundation
import Network

package enum ReferenceResult: Sendable {
    case image(ReferenceImage)
    case page([URL])
}

package enum ReferenceLoader {
    static let maxBytes = 32 * 1024 * 1024
    static let maxPageBytes = 2 * 1024 * 1024
    private static let maxCandidateBytes = 8 * 1024 * 1024

    private static func linkMatches(_ text: String) -> [NSTextCheckingResult] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).filter {
            ["https", "http"].contains($0.url?.scheme?.lowercased() ?? "")
        }
    }

    package static func messageLinks(_ text: String) -> [URL] {
        linkMatches(text).compactMap { match in
            guard let range = Range(match.range, in: text), text[range].contains("://") else { return nil }
            return match.url
        }
    }

    static func withoutLinks(_ text: String, replacement: String = "") -> String {
        let result = NSMutableString(string: text)
        for match in linkMatches(text).reversed() {
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }

    package static func instruction(_ text: String) -> String {
        let instruction = withoutLinks(text).trimmingCharacters(in: .whitespacesAndNewlines)
        return instruction.isEmpty ? "この参考画像に近づけて" : instruction
    }

    @concurrent
    package static func file(_ url: URL) async throws -> ReferenceImage {
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ReferenceError.image
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: maxBytes + 1) else { throw ReferenceError.image }
        guard bytes.count <= maxBytes else { throw ReferenceError.size }
        try Task.checkCancellation()
        return try ReferenceImage(data: bytes)
    }

    package static func allowed(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased(),
              host.contains("."), !host.hasSuffix("."), !host.hasSuffix(".local"),
              !host.hasSuffix(".localhost"), !host.contains(":"),
              let suffix = host.split(separator: ".").last, suffix.contains(where: \.isLetter)
        else { return false }
        return true
    }

    // Apply the same network checks to direct links, page candidates and redirects.
    static func publicAddress(_ address: String) -> Bool {
        if let v4 = IPv4Address(address) {
            let bytes = v4.rawValue
            let a = bytes[0], b = bytes[1]
            return a != 0 && a != 10 && a != 127 && a < 224
                && !(a == 100 && (64...127).contains(b))
                && !(a == 169 && b == 254) && !(a == 172 && (16...31).contains(b))
                && !(a == 192 && b == 168) && !(a == 198 && (18...19).contains(b))
        }
        guard let v6 = IPv6Address(address) else { return false }
        return v6.rawValue[0] & 0xe0 == 0x20
    }

    @concurrent
    static func checkDestination(_ url: URL) async throws {
        guard allowed(url), let host = url.host else { throw ReferenceError.link }
        let addresses = Host(name: host).addresses
        guard !addresses.isEmpty else { throw ReferenceError.response }
        guard addresses.allSatisfy(publicAddress) else { throw ReferenceError.link }
        try Task.checkCancellation()
    }

    // Parse markup locally. Loading a page never runs scripts or fetches its image candidates.
    static func candidates(_ data: Data, base: URL) throws -> [URL] {
        guard data.count <= maxPageBytes else { throw ReferenceError.size }
        guard data.range(of: Data("<!ENTITY".utf8)) == nil,
              let document = try? XMLDocument(data: data, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]) else {
            throw ReferenceError.page
        }
        var results: [URL] = []
        var seen = Set<URL>()
        let root = (try? document.nodes(forXPath: "//base/@href").first?.stringValue)
            .flatMap { URL(string: $0, relativeTo: base)?.absoluteURL } ?? base
        for xpath in ["//meta[@property='og:image' or @property='og:image:secure_url' or @name='twitter:image']/@content",
                      "//img/@src | //img/@data-src", "//img/@srcset | //picture/source/@srcset"] {
            for node in try document.nodes(forXPath: xpath) {
                guard var value = node.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
                if node.name == "srcset" {
                    guard let last = value.split(separator: ",").last?.split(whereSeparator: { $0.isWhitespace }).first else { continue }
                    value = String(last)
                }
                guard let url = URL(string: value, relativeTo: root)?.absoluteURL, allowed(url),
                      !["svg", "ico"].contains(url.pathExtension.lowercased()), seen.insert(url).inserted else { continue }
                results.append(url)
                if results.count == 20 { return results }
            }
        }
        guard !results.isEmpty else { throw ReferenceError.page }
        return results
    }

    @concurrent
    package static func link(_ url: URL, imageOnly: Bool = false) async throws -> ReferenceResult {
        try await checkDestination(url)
        return try await fetch(url, imageOnly: imageOnly, config: .ephemeral,
                               maxImageBytes: imageOnly ? maxCandidateBytes : maxBytes)
    }

    static func fetch(_ url: URL, imageOnly: Bool, config: URLSessionConfiguration,
                      maxImageBytes: Int = maxBytes) async throws -> ReferenceResult {
        guard allowed(url) else { throw ReferenceError.link }
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        let (stream, result) = AsyncThrowingStream<ReferenceTransfer.Payload, Error>.makeStream()
        let delegate = ReferenceTransfer(imageOnly: imageOnly, maxImageBytes: maxImageBytes, result: result)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        session.dataTask(with: url).resume()
        var iterator = stream.makeAsyncIterator()
        guard let payload = try await iterator.next() else { throw CancellationError() }
        try Task.checkCancellation()
        if let base = payload.page { return .page(try candidates(payload.data, base: base)) }
        return .image(try ReferenceImage(data: payload.data))
    }
}

// One transfer per session. URLSession's serial delegate queue owns the mutable buffer.
private final class ReferenceTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Payload: Sendable {
        let data: Data
        let page: URL?
    }

    private let imageOnly: Bool
    private let maxImageBytes: Int
    private let result: AsyncThrowingStream<Payload, Error>.Continuation
    private var page: URL?
    private var limit = 0
    private var data = Data()

    init(imageOnly: Bool, maxImageBytes: Int, result: AsyncThrowingStream<Payload, Error>.Continuation) {
        self.imageOnly = imageOnly
        self.maxImageBytes = maxImageBytes
        self.result = result
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let final = http.url, ReferenceLoader.allowed(final) else {
            result.finish(throwing: ReferenceError.response)
            return completionHandler(.cancel)
        }
        if ["text/html", "application/xhtml+xml"].contains(http.mimeType ?? "") {
            guard !imageOnly else {
                result.finish(throwing: ReferenceError.image)
                return completionHandler(.cancel)
            }
            page = final
        }
        limit = page == nil ? maxImageBytes : ReferenceLoader.maxPageBytes
        guard http.expectedContentLength <= limit else {
            result.finish(throwing: ReferenceError.size)
            return completionHandler(.cancel)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard chunk.count <= limit - data.count else {
            result.finish(throwing: ReferenceError.size)
            dataTask.cancel()
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { result.finish(throwing: error); return }
        result.yield(Payload(data: data, page: page))
        result.finish()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let target = request.url, (try? await ReferenceLoader.checkDestination(target)) != nil else { return nil }
        return request
    }
}
