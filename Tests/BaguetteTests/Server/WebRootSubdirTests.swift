import Testing
import Foundation
import HTTPTypes
import Hummingbird
import NIOCore
@testable import Baguette
@testable import BaguetteDevice

/// `WebRoot` resolves nested asset paths (e.g. `farm/farm.html`) so the
/// device-farm UI can live in its own subfolder under `Resources/Web/`
/// instead of bloating the flat root. These tests pin the lookup
/// behavior so a future refactor of `Bundle.url(forResource:…)` or the
/// source-tree fallback can't silently break the `/farm` route.
@Suite("WebRoot subdirectory lookup", .serialized)
struct WebRootSubdirTests {

    @Test func `should serve a file in a subdirectory of the BAGUETTE_WEB_DIR web root`() throws {
        let tmp = try makeTempWebTree(files: [
            "farm/farm.html": "<!doctype html><title>farm</title>",
            "farm/farm.css":  "body{}",
        ])
        defer { try? FileManager.default.removeItem(at: tmp) }

        setenv("BAGUETTE_WEB_DIR", tmp.path, 1)
        defer { unsetenv("BAGUETTE_WEB_DIR") }

        let html = WebRoot.string(named: "farm/farm.html")
        let css  = WebRoot.string(named: "farm/farm.css")
        #expect(html?.contains("<title>farm</title>") == true)
        #expect(css == "body{}")
    }

    @Test func `should emit a base at the forwarded prefix and root path before any asset`() async throws {
        let tmp = try makeTempWebTree(files: [
            "sim.html": #"<!doctype html><html><head><link rel="stylesheet" href="vendor/a.css"></head></html>"#,
        ])
        defer { try? FileManager.default.removeItem(at: tmp) }
        setenv("BAGUETTE_WEB_DIR", tmp.path, 1)
        defer { unsetenv("BAGUETTE_WEB_DIR") }

        let request = Request(head: HTTPRequest(method: .get, scheme: nil, authority: "localhost:8421",
            path: "/team/devices/U", headerFields: [HTTPField.Name("X-Forwarded-Prefix")!: "/proxy/test"]),
            body: .init(buffer: ByteBuffer()))
        let response = Server.htmlPage("sim.html", request: request, rootPath: try RootPath("/team"))
        let body = HTMLBody()
        try await response.body.write(body)
        let html = String(decoding: await body.data, as: UTF8.self)
        let base = try #require(html.range(of: #"<base href="/proxy/test/team/">"#))
        #expect(base.upperBound <= html.range(of: "vendor/a.css")!.lowerBound)
    }

    @Test func `should find nothing when a nested asset is missing`() throws {
        let tmp = try makeTempWebTree(files: [:])
        defer { try? FileManager.default.removeItem(at: tmp) }

        setenv("BAGUETTE_WEB_DIR", tmp.path, 1)
        defer { unsetenv("BAGUETTE_WEB_DIR") }

        #expect(WebRoot.data(named: "farm/does-not-exist.js") == nil)
    }

    @Test func `should refuse a path that escapes the BAGUETTE_WEB_DIR web root`() throws {
        let tmp = try makeTempWebTree(files: [
            "farm/farm.html": "<!doctype html><title>farm</title>",
        ])
        let outside = tmp.deletingLastPathComponent()
            .appendingPathComponent("baguette-outside-\(UUID().uuidString).txt")
        defer {
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.removeItem(at: outside)
        }
        try "outside".write(to: outside, atomically: true, encoding: .utf8)

        setenv("BAGUETTE_WEB_DIR", tmp.path, 1)
        defer { unsetenv("BAGUETTE_WEB_DIR") }

        #expect(WebRoot.string(named: "../\(outside.lastPathComponent)") == nil)
        #expect(WebRoot.string(named: "farm/../../\(outside.lastPathComponent)") == nil)
        #expect(WebRoot.string(named: "farm/%2e%2e/\(outside.lastPathComponent)") == nil)
    }

    // MARK: - helpers

    private func makeTempWebTree(files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("baguette-webroot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, contents) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
        return root
    }
}

private actor HTMLBody: ResponseBodyWriter {
    var data = Data()
    func write(_ buffer: ByteBuffer) { data.append(Data(buffer: buffer)) }
    func finish(_ trailingHeaders: HTTPFields?) {}
}
