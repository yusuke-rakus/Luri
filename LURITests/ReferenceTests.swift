import CoreImage
import Foundation
import ImageIO
import Testing
@testable import LURICore

private final class ReferenceProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let page = url.path == "/album" || url.path == "/oversize"
        let data: Data
        if page {
            data = Data("""
                <!doctype html><html><head><base href="/photos/">
                <meta content="sun.jpg?a=1&amp;b=2" property="og:image"></head>
                <body><img src="sun.jpg?a=1&amp;b=2"><img src="//cdn.example.org/night.jpg">
                <img src="file:///private/test.jpg"><img src="https://127.0.0.1/secret"></body></html>
                """.utf8)
        } else {
            let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 2048, height: 512))
            data = Imaging.context.jpegRepresentation(of: image, colorSpace: Imaging.sRGB)!
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": page ? "text/html" : "image/jpeg"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if url.path == "/oversize" {
            client?.urlProtocol(self, didLoad: Data(count: ReferenceLoader.maxPageBytes))
        }
        client?.urlProtocol(self, didLoad: data.prefix(data.count / 2))
        client?.urlProtocol(self, didLoad: data.suffix(data.count - data.count / 2))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func referenceWebAndDirectImage() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ReferenceProtocol.self]
    let page = try #require(URL(string: "https://example.org/album"))
    let oversized = try #require(URL(string: "https://example.org/oversize"))
    await #expect(throws: ReferenceError.size) {
        try await ReferenceLoader.fetch(oversized, imageOnly: false, config: config)
    }
    let result = try await ReferenceLoader.fetch(page, imageOnly: false, config: config)
    guard case .page(let urls) = result else { Issue.record("Expected candidates"); return }
    #expect(urls.map(\.absoluteString) == ["https://example.org/photos/sun.jpg?a=1&b=2", "https://cdn.example.org/night.jpg"])
    let url = try #require(urls.first)
    guard case .image(let ref) = try await ReferenceLoader.fetch(url, imageOnly: true, config: config) else {
        Issue.record("Expected image"); return
    }
    let source = try #require(CGImageSourceCreateWithData(ref.jpeg as CFData, nil))
    let info = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    #expect(info[kCGImagePropertyPixelWidth as String] as? Int == 768)
    #expect(info[kCGImagePropertyPixelHeight as String] as? Int == 192)
    #expect(info[kCGImagePropertyGPSDictionary as String] == nil)
    #expect(info[kCGImagePropertyExifDictionary as String] == nil)
    await #expect(throws: ReferenceError.image) {
        try await ReferenceLoader.fetch(page, imageOnly: true, config: config)
    }
    await #expect(throws: ReferenceError.size) {
        try await ReferenceLoader.fetch(url, imageOnly: true, config: config, maxImageBytes: 32)
    }
}

@Test func referenceURLInChatAndCandidateValidation() throws {
    let url = "https://example.org/gallery?private=123"
    let text = "この見本に寄せて（\(url)）。"
    #expect(ReferenceLoader.messageLinks(text).map(\.absoluteString) == [url])
    #expect(!ReferenceLoader.instruction(text).contains("private"))
    #expect(ReferenceLoader.instruction(url) == "この参考画像に近づけて")
    #expect(ReferenceLoader.messageLinks("example.org").isEmpty)
    let reply = try AssistantReply.parseReference(#"{"kind":"reference","message":"影が近い","candidate":2}"#, count: 2)
    #expect(reply.kind == .reference && reply.candidate == 2)
    for candidate in ["0", "3", "true", "1.5"] {
        #expect(throws: AssistantFailure.invalid) {
            try AssistantReply.parseReference(#"{"kind":"reference","message":"影が近い","candidate":\#(candidate)}"#, count: 2)
        }
    }
}

@Test func invalidReferences() throws {
    for link in ["file:///tmp/a", "https://localhost/", "https://10.0.0.1/a", "https://[::1]/",
                 "https://account:password@example.org/", "http://example.org/"] {
        #expect(!ReferenceLoader.allowed(try #require(URL(string: link))))
    }
    for address in ["127.0.0.1", "10.0.0.1", "192.168.1.2", "169.254.169.254", "172.16.0.1", "::1", "fc00::1", "::ffff:127.0.0.1"] {
        #expect(!ReferenceLoader.publicAddress(address))
    }
    #expect(ReferenceLoader.publicAddress("1.1.1.1"))
    #expect(throws: ReferenceError.image) { try ReferenceImage(data: Data("bad".utf8)) }
    #expect(throws: ReferenceError.page) {
        try ReferenceLoader.candidates(Data("<html><body>none</body></html>".utf8), base: URL(string: "https://example.org")!)
    }
    #expect(throws: ReferenceError.size) {
        try ReferenceLoader.candidates(Data(count: ReferenceLoader.maxPageBytes + 1), base: URL(string: "https://example.org")!)
    }
}
