import Foundation
import Testing
@testable import BaguetteDeviceFamilies

/// Whether a simulator came up slim, read from the launch settings simslim
/// writes for it, so a listing says what actually happened.
@Suite("SlimMarks")
struct SlimMarksTests {
    private func plist(_ entries: [String: Bool]) -> Data {
        try! PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0)
    }

    private func folder(_ udid: String, _ entries: [String: Bool]?) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = root.appendingPathComponent("com.apple.CoreSimulator.SimDevice.\(udid)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let entries { try plist(entries).write(to: dir.appendingPathComponent("disabled.plist")) }
        return root
    }

    private func many(_ count: Int, off: Bool) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { ("com.apple.label\($0)", off) })
    }

    @Test func `should read a simulator as slim when its launch settings switch many services off`() throws {
        let root = try folder("U1", many(150, off: true))
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(SlimMarks(root: root).isSlim(udid: "U1"))
    }

    @Test func `should read a simulator as full when it has no launch settings`() throws {
        let root = try folder("U1", nil)
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(!SlimMarks(root: root).isSlim(udid: "U1"))
    }

    @Test func `should read a simulator as full when its launch settings switch only a few services off`() throws {
        let root = try folder("U1", many(17, off: false).merging(many(5, off: true)) { $1 })
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(!SlimMarks(root: root).isSlim(udid: "U1"))
    }
}
