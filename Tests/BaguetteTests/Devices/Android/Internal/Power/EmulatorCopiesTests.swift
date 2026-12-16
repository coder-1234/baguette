import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies

/// A read-only copy of an AVD started on a free copy port, its writes kept
/// in a scratch folder of its own — with the emulator's launch stood in for.
@Suite("EmulatorCopies")
struct EmulatorCopiesTests {
    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var _all: [(argv: [String], env: [String: String])] = []
        var all: [(argv: [String], env: [String: String])] { lock.withLock { _all } }
        func add(_ argv: [String], _ env: [String: String]) { lock.withLock { _all.append((argv, env)) } }
    }

    private func copies(_ launches: Launches, busy: Set<Int> = [], clean: Bool = true,
                        scratchRoot: URL) -> EmulatorCopies {
        EmulatorCopies(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                       portsInUse: { busy },
                       isClean: { _ in clean },
                       scratch: { scratchRoot.appendingPathComponent("\($0)") },
                       launch: { tool, argv, env in launches.add([tool.path] + argv, env) })
    }

    private func root() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("copies-test-\(UUID())")
    }

    @Test func `should start a copy read-only from its clean snapshot on the first free copy port`() throws {
        let launches = Launches(), root = root()

        let id = try copies(launches, scratchRoot: root).create(fromAVD: "Simmer_API36_Pixel9")

        #expect(id == "Simmer_API36_Pixel9-5600")
        #expect(launches.all.map(\.argv) == [["/sdk/emulator/emulator", "-avd", "Simmer_API36_Pixel9",
            "-read-only", "-snapshot", "simmer_clean", "-no-snapshot-save", "-no-window", "-no-audio",
            "-port", "5600", "-grpc", "8600", "-grpc-use-token"]])
        let scratch = root.appendingPathComponent("5600").path
        #expect(launches.all.first?.env["ANDROID_TMP"] == scratch)
        // Its own TMPDIR would hide the screen it shares with baguette.
        #expect(launches.all.first?.env["TMPDIR"] == nil)
    }

    @Test func `should give copies made one after the other different ports before either listens`() throws {
        let copies = copies(Launches(), scratchRoot: root())

        let first = try copies.create(fromAVD: "Pixel"), second = try copies.create(fromAVD: "Pixel")

        #expect([first, second] == ["Pixel-5600", "Pixel-5602"])
    }

    @Test func `should remove scratch folders left by copies no longer running, keeping a running copy's`() throws {
        let root = root()
        for port in ["5600", "5602"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(port), withIntermediateDirectories: true)
        }

        copies(Launches(), busy: [5602], scratchRoot: root).sweep(root: root)

        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["5602"])
    }

    @Test func `should keep a starting copy's scratch folder, though it doesn't listen yet, when sweeping`() throws {
        let root = root()
        let copies = copies(Launches(), scratchRoot: root)
        _ = try copies.create(fromAVD: "Pixel")

        copies.sweep(root: root)

        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["5600"])
    }

    @Test func `should skip a port pair when either of its ports is in use`() throws {
        let launches = Launches()

        let id = try copies(launches, busy: [5600, 5603], scratchRoot: root()).create(fromAVD: "Pixel")

        #expect(id == "Pixel-5604")
    }

    @Test func `should start a copy in an empty scratch folder when an earlier copy left files behind`() throws {
        let root = root(), left = root.appendingPathComponent("5600/emulator-old.qcow2")
        try FileManager.default.createDirectory(at: left.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: left)

        _ = try copies(Launches(), scratchRoot: root).create(fromAVD: "Pixel")

        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("5600").path).isEmpty)
    }

    @Test func `should refuse a copy when every copy port is in use`() {
        let busy = Set(AndroidDevice.copyPorts.map { $0 })

        #expect(throws: EmulatorCopiesError.noFreePort) {
            try copies(Launches(), busy: busy, scratchRoot: root()).create(fromAVD: "Pixel")
        }
    }

    @Test func `should refuse a copy when its AVD has no current clean snapshot`() {
        let launches = Launches()

        #expect(throws: EmulatorCopiesError.notATemplate(avd: "Pixel")) {
            try copies(launches, clean: false, scratchRoot: root()).create(fromAVD: "Pixel")
        }
        #expect(launches.all.isEmpty)
    }
}
