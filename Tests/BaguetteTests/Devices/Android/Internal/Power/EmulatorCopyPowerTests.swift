import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies

/// A read-only copy of an AVD turned off: its console told to stop, its own
/// scratch folder removed, and its AVD — the template — never touched.
@Suite("EmulatorCopyPower")
struct EmulatorCopyPowerTests {
    private func folders() throws -> (avd: URL, scratch: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-test-\(UUID())")
        let avd = root.appendingPathComponent("Pixel.avd"), scratch = root.appendingPathComponent("scratch-5600")
        for dir in [avd.appendingPathComponent("snapshots/simmer_clean"), scratch] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: avd.appendingPathComponent("userdata-qemu.img"))
        try Data("x".utf8).write(to: scratch.appendingPathComponent("emulator-a.qcow2"))
        return (avd, scratch)
    }

    private func power(_ fake: FakeDevicectl, scratch: URL) -> EmulatorCopyPower {
        EmulatorCopyPower(serial: "emulator-5600",
                          adb: AndroidTool(executable: URL(fileURLWithPath: "/opt/homebrew/bin/adb"), makeSubprocess: fake.make),
                          scratch: scratch, isRunning: { false })
    }

    @Test func `should stop a copy and remove its scratch disk when turned off`() throws {
        let fake = FakeDevicectl(), (avd, scratch) = try folders()

        try power(fake, scratch: scratch).turnOff()

        #expect(fake.arguments == [["-s", "emulator-5600", "emu", "kill"]])
        #expect(!FileManager.default.fileExists(atPath: scratch.path))
        #expect(FileManager.default.fileExists(atPath: avd.appendingPathComponent("userdata-qemu.img").path))
    }

    @Test func `should remove a copy's scratch disk only once it has exited, when it is slow to stop`() throws {
        let fake = FakeDevicectl(), (_, scratch) = try folders()
        let checks = Counter()
        var power = power(fake, scratch: scratch)
        power.isRunning = {
            // Still exiting, it writes once more into its scratch folder.
            if checks.next() < 3 { try? Data("x".utf8).write(to: scratch.appendingPathComponent("late.qcow2")); return true }
            return false
        }

        try power.turnOff()

        #expect(!FileManager.default.fileExists(atPath: scratch.path))
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
    }

    @Test func `should leave its AVD untouched when a copy is erased`() throws {
        let fake = FakeDevicectl(), (avd, scratch) = try folders()

        try power(fake, scratch: scratch).erase()

        #expect(fake.arguments == [["-s", "emulator-5600", "emu", "kill"]])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: avd.path)) == ["snapshots", "userdata-qemu.img"])
    }

    @Test func `should refuse to turn a stopped copy back on`() throws {
        let (_, scratch) = try folders()

        #expect(throws: EmulatorCopyPowerError.notRestartable) { try power(FakeDevicectl(), scratch: scratch).turnOn() }
    }
}
