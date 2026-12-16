import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies

/// An emulator turned on and off: its AVD started headless, its console told
/// to stop — with adb's and the emulator's processes stood in for.
@Suite("EmulatorPower")
struct EmulatorPowerTests {
    private static let emulatorTool = URL(fileURLWithPath: "/sdk/emulator/emulator")

    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var _all: [[String]] = []
        var all: [[String]] { lock.withLock { _all } }
        func add(_ argv: [String]) { lock.withLock { _all.append(argv) } }
    }

    private func power(serial: String?, _ fake: FakeDevicectl, _ launches: Launches,
                       folder: URL = URL(fileURLWithPath: "/avd/baguette_pixel.avd"),
                       stopWait: Duration = .seconds(30), emulator: URL = emulatorTool) -> EmulatorPower {
        EmulatorPower(avd: "baguette_pixel", emulator: emulator,
                      adb: AndroidTool(executable: URL(fileURLWithPath: "/opt/homebrew/bin/adb"), makeSubprocess: fake.make),
                      folder: folder, stopWait: stopWait,
                      running: { [RunningEmulator(serial: "emulator-5556", avd: "other_pixel", control: nil)]
                          + (serial.map { [RunningEmulator(serial: $0, avd: "baguette_pixel", control: nil)] } ?? []) },
                      launch: { tool, arguments in launches.add([tool.path] + arguments) })
    }

    /// An AVD folder as avdmanager leaves it after a few boots.
    private func usedAVD() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("avd-test-\(UUID()).avd")
        let fm = FileManager.default
        try fm.createDirectory(at: folder.appendingPathComponent("snapshots/default_boot"), withIntermediateDirectories: true)
        for name in ["config.ini", "userdata.img", "userdata-qemu.img", "userdata-qemu.img.qcow2",
                     "cache.img", "cache.img.qcow2", "snapshots/default_boot/ram.bin"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        return folder
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test func `should leave a running copy alone when its AVD is turned off`() throws {
        let fake = FakeDevicectl()

        try power(serial: "emulator-5600", fake, Launches()).turnOff()

        #expect(fake.arguments.isEmpty)
    }

    @Test func `should turn an emulator on by starting its AVD with no window`() throws {
        let launches = Launches()

        try power(serial: nil, FakeDevicectl(), launches).turnOn()

        #expect(launches.all == [["/sdk/emulator/emulator", "-avd", "baguette_pixel", "-no-window", "-no-audio"]])
    }

    /// An SDK with an emulator and the system image a test AVD names.
    private func sdk() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sdk-test-\(UUID())")
        let fm = FileManager.default
        for dir in ["emulator", "system-images/android-36/google_apis/arm64-v8a"] {
            try fm.createDirectory(at: root.appendingPathComponent(dir), withIntermediateDirectories: true)
            try Data("Pkg.Revision=1\n".utf8).write(to: root.appendingPathComponent("\(dir)/source.properties"))
        }
        return root
    }

    /// An AVD that setup booted once and saved clean, stamped with the SDK it was saved under.
    private func cleanAVD(sdk: URL) throws -> URL {
        let folder = try usedAVD()
        try Data("image.sysdir.1=system-images/android-36/google_apis/arm64-v8a/\n".utf8)
            .write(to: folder.appendingPathComponent("config.ini"))
        let clean = folder.appendingPathComponent("snapshots/\(EmulatorPower.cleanSnapshot)")
        try FileManager.default.createDirectory(at: clean, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: clean.appendingPathComponent("ram.bin"))
        let stamp = try ["emulator/source.properties", "system-images/android-36/google_apis/arm64-v8a/source.properties"]
            .map { try Data(contentsOf: sdk.appendingPathComponent($0)) }
            .reduce(Data(), +) + Data(contentsOf: folder.appendingPathComponent("config.ini"))
        try stamp.write(to: folder.appendingPathComponent("\(EmulatorPower.cleanSnapshot).stamp"))
        return folder
    }

    @Test func `should restore the clean snapshot without saving over it when the AVD has one`() throws {
        let launches = Launches()
        let sdk = try sdk()
        let folder = try cleanAVD(sdk: sdk)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sdk) }
        let emulator = sdk.appendingPathComponent("emulator/emulator")

        try power(serial: nil, FakeDevicectl(), launches, folder: folder, emulator: emulator).turnOn()

        #expect(launches.all == [[emulator.path, "-avd", "baguette_pixel", "-no-window", "-no-audio",
                                  "-snapshot", "simmer_clean", "-no-snapshot-save"]])
    }

    @Test func `should wipe and boot cold when the emulator changed since the clean snapshot`() throws {
        let launches = Launches()
        let sdk = try sdk()
        let folder = try cleanAVD(sdk: sdk)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sdk) }
        try Data("Pkg.Revision=2\n".utf8).write(to: sdk.appendingPathComponent("emulator/source.properties"))
        let emulator = sdk.appendingPathComponent("emulator/emulator")

        try power(serial: nil, FakeDevicectl(), launches, folder: folder, emulator: emulator).turnOn()

        #expect(launches.all == [[emulator.path, "-avd", "baguette_pixel", "-no-window", "-no-audio"]])
        #expect(try names(in: folder) == ["config.ini", "userdata.img", "simmer_clean.stamp"])
    }

    @Test func `should wipe and boot cold when the AVD's config changed since the clean snapshot`() throws {
        let launches = Launches()
        let sdk = try sdk()
        let folder = try cleanAVD(sdk: sdk)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sdk) }
        let config = folder.appendingPathComponent("config.ini")
        try (Data(contentsOf: config) + Data("hw.lcd.width = 1280\n".utf8)).write(to: config)

        try power(serial: nil, FakeDevicectl(), launches, folder: folder,
                  emulator: sdk.appendingPathComponent("emulator/emulator")).turnOn()

        #expect(launches.all.first?.contains("-snapshot") == false)
        #expect(!(try names(in: folder).contains("userdata-qemu.img.qcow2")))
    }

    @Test func `should keep the disk and clean snapshot but drop other snapshots when erasing a saved AVD`() throws {
        let sdk = try sdk()
        let folder = try cleanAVD(sdk: sdk)
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: sdk) }

        try power(serial: nil, FakeDevicectl(), Launches(), folder: folder,
                  emulator: sdk.appendingPathComponent("emulator/emulator")).erase()

        #expect(try names(in: folder) == ["config.ini", "userdata.img", "userdata-qemu.img", "userdata-qemu.img.qcow2",
                                          "cache.img", "cache.img.qcow2", "snapshots", "simmer_clean.stamp"])
        #expect(try names(in: folder.appendingPathComponent("snapshots")) == ["simmer_clean"])
    }

    @Test func `should boot an AVD with no clean snapshot from the disk it has`() throws {
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }

        try power(serial: nil, FakeDevicectl(), Launches(), folder: folder).turnOn()

        #expect(try names(in: folder).contains("userdata-qemu.img.qcow2"))
    }

    @Test func `should turn a running emulator off through its console`() throws {
        let fake = FakeDevicectl()

        try power(serial: "emulator-5554", fake, Launches()).turnOff()

        #expect(fake.arguments == [["-s", "emulator-5554", "emu", "kill"]])
    }

    @Test func `should leave an emulator that isn't running as it is when turned off`() throws {
        let fake = FakeDevicectl()

        try power(serial: nil, fake, Launches()).turnOff()

        #expect(fake.arguments.isEmpty)
    }

    @Test func `should stop a running emulator and wipe its data and snapshots when erased`() throws {
        let fake = FakeDevicectl()
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }

        try power(serial: "emulator-5554", fake, Launches(), folder: folder).erase()

        #expect(fake.arguments == [["-s", "emulator-5554", "emu", "kill"]])
        #expect(try names(in: folder) == ["config.ini", "userdata.img"])
    }

    @Test func `should wipe an emulator that isn't running when erased`() throws {
        let fake = FakeDevicectl()
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }

        try power(serial: nil, fake, Launches(), folder: folder).erase()

        #expect(fake.arguments.isEmpty)
        #expect(try names(in: folder) == ["config.ini", "userdata.img"])
    }

    /// Holds the AVD as a running emulator does, until the returned file is closed.
    private func hold(_ folder: URL) throws -> Int32 {
        let lock = folder.appendingPathComponent("multiinstance.lock")
        try Data().write(to: lock)
        let held = open(lock.path, O_RDONLY)
        #expect(flock(held, LOCK_EX | LOCK_NB) == 0)
        return held
    }

    @Test func `should erase an emulator that died without being told to stop`() throws {
        let fake = FakeDevicectl()
        fake.status = 1
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("multiinstance.lock"))

        try power(serial: "emulator-5554", fake, Launches(), folder: folder, stopWait: .milliseconds(50)).erase()

        #expect(try names(in: folder) == ["config.ini", "userdata.img", "multiinstance.lock"])
    }

    @Test func `should fail to turn off an emulator that refuses to stop when it still holds its AVD`() throws {
        let fake = FakeDevicectl()
        fake.status = 1
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = try hold(folder)
        defer { close(held) }

        #expect(throws: (any Error).self) {
            try power(serial: "emulator-5554", fake, Launches(), folder: folder).turnOff()
        }
    }

    @Test func `should stop and erase an emulator that was still starting when erased`() throws {
        let fake = FakeDevicectl()
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }
        let held = try hold(folder)
        fake.afterRun = { _ in close(held) }
        let calls = Launches()
        var power = power(serial: nil, fake, Launches(), folder: folder, stopWait: .seconds(5))
        power.running = {
            calls.add([])
            return calls.all.count < 3 ? [] : [RunningEmulator(serial: "emulator-5554", avd: "baguette_pixel", control: nil)]
        }

        try power.erase()

        #expect(fake.arguments == [["-s", "emulator-5554", "emu", "kill"]])
        #expect(try names(in: folder) == ["config.ini", "userdata.img", "multiinstance.lock"])
    }

    @Test func `should erase an emulator whose lock files outlived it`() throws {
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("multiinstance.lock"))
        try Data().write(to: folder.appendingPathComponent("hardware-qemu.ini.lock"))

        try power(serial: nil, FakeDevicectl(), Launches(), folder: folder, stopWait: .milliseconds(50)).erase()

        #expect(!(try names(in: folder).contains("userdata-qemu.img")))
    }

    @Test func `should refuse to erase an emulator that is still running when it was told to stop`() throws {
        let folder = try usedAVD()
        defer { try? FileManager.default.removeItem(at: folder) }
        let lock = folder.appendingPathComponent("multiinstance.lock")
        try Data().write(to: lock)
        let held = open(lock.path, O_RDONLY)
        defer { close(held) }
        #expect(flock(held, LOCK_EX | LOCK_NB) == 0)

        #expect(throws: EmulatorPowerError.stillRunning(avd: "baguette_pixel")) {
            try power(serial: "emulator-5554", FakeDevicectl(), Launches(), folder: folder, stopWait: .milliseconds(50)).erase()
        }
        #expect(try names(in: folder).contains("userdata-qemu.img"))
    }
}
