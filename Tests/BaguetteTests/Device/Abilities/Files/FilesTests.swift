import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// A device's files, read and written whole: an emulator's through adb, a
/// simulator's in its own data on the Mac.
@Suite("Files")
struct FilesTests {
    private let adb = URL(fileURLWithPath: "/opt/homebrew/bin/adb")

    // MARK: - Android

    @Test func `should read a file off the emulator as the bytes it holds`() async throws {
        let fake = FakeDevicectl()
        fake.outputFor = { arguments in
            FileManager.default.createFile(atPath: arguments.last!, contents: Data([0, 1, 2, 255])); return nil
        }
        let files = AndroidFiles(serial: "emulator-5554", adb: adb, makeSubprocess: fake.make)

        let data = try await files.read("/sdcard/r 1.mp4")

        #expect(data == Data([0, 1, 2, 255]))
        #expect(Array(fake.arguments.first?.prefix(4) ?? []) == ["-s", "emulator-5554", "pull", "/sdcard/r 1.mp4"])
        #expect(!FileManager.default.fileExists(atPath: fake.arguments.first!.last!))
    }

    @Test func `should say why when the emulator can't read the file`() async throws {
        let fake = FakeDevicectl()
        fake.output = Data("adb: error: failed to stat remote object '/sdcard/x': No such file or directory\n".utf8)
        fake.status = 1
        let files = AndroidFiles(serial: "e", adb: adb, makeSubprocess: fake.make)

        await #expect(throws: FilesError.failed("adb: error: failed to stat remote object '/sdcard/x': No such file or directory")) {
            try await files.read("/sdcard/x")
        }
    }

    @Test func `should write a file onto the emulator`() async throws {
        let fake = FakeDevicectl()
        let pushed = Pushed()
        fake.outputFor = { arguments in pushed.data = FileManager.default.contents(atPath: arguments[3]); return nil }
        let files = AndroidFiles(serial: "e", adb: adb, makeSubprocess: fake.make)

        try await files.write(Data("hello".utf8), to: "/sdcard/it's.txt")

        #expect(fake.arguments.first?[2] == "push")
        #expect(fake.arguments.first?.last == "/sdcard/it's.txt")
        #expect(pushed.data == Data("hello".utf8))
    }

    // MARK: - simulator

    private func simulator() -> (SimulatorFiles, URL) {
        let set = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)")
        return (SimulatorFiles(udid: "U1", deviceSetPath: set.path), set)
    }

    @Test func `should keep a file named by a relative path in the device's own folder, where its commands write`() async throws {
        let (files, set) = simulator()
        defer { try? FileManager.default.removeItem(at: set) }

        try await files.write(Data("a".utf8), to: "notes/a.txt")

        let kept = set.appendingPathComponent("U1/data/tmp/baguette/notes/a.txt")
        #expect(try Data(contentsOf: kept) == Data("a".utf8))
        #expect(try await files.read("notes/a.txt") == Data("a".utf8))
    }

    @Test func `should read a file anywhere in the device's data, such as an app's container`() async throws {
        let (files, set) = simulator()
        defer { try? FileManager.default.removeItem(at: set) }
        let container = set.appendingPathComponent("U1/data/Containers/Data/Application/X/Documents")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try Data("db".utf8).write(to: container.appendingPathComponent("app.db"))

        #expect(try await files.read(container.appendingPathComponent("app.db").path) == Data("db".utf8))
    }

    @Test func `should refuse a file outside the device's data`() async throws {
        let (files, set) = simulator()
        defer { try? FileManager.default.removeItem(at: set) }
        for path in ["/etc/passwd", "../../../../x", set.appendingPathComponent("U2/data/a").path, "~/x"] {
            await #expect(throws: FilesError.outside(path)) { try await files.read(path) }
            await #expect(throws: FilesError.outside(path)) { try await files.write(Data(), to: path) }
        }
    }
}

private final class Pushed: @unchecked Sendable { var data: Data? }
