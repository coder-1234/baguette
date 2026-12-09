import Foundation
import Testing
@testable import Baguette

@Suite("ServerScratch")
struct ServerScratchTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scratch-test-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func make(_ name: String, in folder: URL) throws {
        let dir = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("payload"))
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test func `should clear runs and uploads left by an earlier server`() throws {
        let tmp = try folder()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try make("baguette-runs-\(UUID())", in: tmp)
        try make("baguette-runs-\(UUID())", in: tmp)
        try make("baguette-upload-\(UUID())", in: tmp)

        ServerScratch(folder: tmp).clear()

        #expect(try names(in: tmp).isEmpty)
    }

    @Test func `should clear camera sources staged by an earlier server`() throws {
        let tmp = try folder()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try make("baguette-camera-source", in: tmp)

        ServerScratch(folder: tmp).clear()

        #expect(try names(in: tmp).isEmpty)
    }

    @Test func `should keep files that are not the server's scratch when clearing`() throws {
        let tmp = try folder()
        defer { try? FileManager.default.removeItem(at: tmp) }
        try make("baguette-runs-\(UUID())", in: tmp)
        try make("com.apple.something", in: tmp)
        try make("baguette-stdin-\(UUID())", in: tmp)
        try make("my-baguette-runs-x", in: tmp)

        ServerScratch(folder: tmp).clear()

        #expect(try names(in: tmp).count == 3)
        #expect(try names(in: tmp).allSatisfy { !$0.hasPrefix("baguette-runs-") })
    }

    @Test func `should leave nothing to clear when the folder is missing`() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("scratch-missing-\(UUID())")

        ServerScratch(folder: missing).clear()

        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }
}
