import BaguetteDevice
import Foundation

/// An emulator turned on and off. On: its AVD started headless, as
/// `baguette boot` starts a simulator — no window, no audio — and left
/// running after baguette exits. Off: its console told to stop
/// (`adb emu kill`); an emulator that isn't running stays as it is.
/// Erased: off, then its user data, cache and snapshots removed from the
/// AVD folder, so the next start copies a fresh `userdata.img` and boots
/// cold instead of restoring what the last user left. An AVD that setup
/// saved clean (`snapshots/simmer_clean`) keeps its disk and that snapshot:
/// each start restores it without saving back, seconds instead of a cold
/// boot, and with nothing the last user left. Only while it is current:
/// a snapshot that no longer loads boots the disk the last user left, so
/// setup stamps it (`simmer_clean.stamp`: the emulator's and system
/// image's `source.properties`, then `config.ini`) and a stamp that no
/// longer matches wipes everything and boots cold.
struct EmulatorPower: Power {
    /// The snapshot setup saves of a freshly booted AVD.
    static let cleanSnapshot = "simmer_clean"

    /// What a boot writes over the AVD's own image; the emulator makes
    /// each again from the image when it is missing.
    static let wiped = ["userdata-qemu.img", "userdata-qemu.img.qcow2", "cache.img", "cache.img.qcow2", "snapshots"]

    let avd: String
    let emulator: URL
    let adb: AndroidTool
    var folder: URL
    /// How long a stopped emulator may take to let go of its AVD.
    var stopWait: Duration = .seconds(30)
    /// The emulators running now. Read at each call: the device list this
    /// power came from may be seconds old, from before a boot or a crash.
    var running: @Sendable () -> [RunningEmulator] = { RunningEmulator.all() }
    var launch: @Sendable (URL, [String]) throws -> Void = { try DetachedLaunch.run($0, $1) }

    /// adb's serial for this AVD while it runs; nil when it is off. Its
    /// read-only copies run under the same AVD name, and are never it.
    private var serial: String? {
        running().first { $0.avd == avd && AndroidDevice.copyPort(ofSerial: $0.serial) == nil }?.serial
    }

    func turnOn() throws {
        if hasStaleSnapshot { try wipe() }
        let restore = hasCleanSnapshot ? ["-snapshot", Self.cleanSnapshot, "-no-snapshot-save"] : []
        try launch(emulator, ["-avd", avd, "-no-window", "-no-audio"] + restore)
    }

    /// A console that refuses is no failure when nothing holds the AVD: the
    /// emulator died and left its discovery file behind.
    func turnOff() throws { try turnOff(serial) }

    private func turnOff(_ serial: String?) throws {
        guard let serial else { return }
        do { _ = try adb.runAndWait(["-s", serial, "emu", "kill"]) }
        catch where !holdsLock() { return }
    }

    func erase() throws {
        let told = serial
        try turnOff(told)
        try waitUntilReleased(told)
        let fm = FileManager.default
        if hasCleanSnapshot {
            let snapshots = folder.appendingPathComponent("snapshots")
            for name in try fm.contentsOfDirectory(atPath: snapshots.path) where name != Self.cleanSnapshot {
                try fm.removeItem(at: snapshots.appendingPathComponent(name))
            }
            return
        }
        try wipe()
    }

    private func wipe() throws {
        let fm = FileManager.default
        for name in Self.wiped {
            let item = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: item.path) { try fm.removeItem(at: item) }
        }
    }

    private var snapshotSaved: Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("snapshots/\(Self.cleanSnapshot)").path)
    }

    /// Saved, but the SDK or config changed since: the disk is the last user's.
    private var hasStaleSnapshot: Bool { snapshotSaved && !hasCleanSnapshot }

    /// The clean snapshot is there and its stamp still matches the SDK and config.
    var hasCleanSnapshot: Bool {
        guard snapshotSaved,
              let saved = try? Data(contentsOf: folder.appendingPathComponent("\(Self.cleanSnapshot).stamp")),
              let now = currentStamp else { return false }
        return saved == now
    }

    private var currentStamp: Data? {
        let config = folder.appendingPathComponent("config.ini")
        guard let ini = try? String(contentsOf: config, encoding: .utf8),
              let sysdir = AVDImage.value(of: "image.sysdir.1", inConfig: ini) else { return nil }
        let sdk = emulator.deletingLastPathComponent().deletingLastPathComponent()
        let parts = [emulator.deletingLastPathComponent().appendingPathComponent("source.properties"),
                     sdk.appendingPathComponent(sysdir).appendingPathComponent("source.properties"), config]
        let data = parts.compactMap { try? Data(contentsOf: $0) }
        return data.count == parts.count ? data.reduce(Data(), +) : nil
    }

    /// A running emulator holds an flock on `multiinstance.lock` in its AVD
    /// folder; wiping under it would corrupt the image it still writes to.
    /// The lock files themselves outlive it (even a clean exit leaves
    /// `multiinstance.lock`), so only a lock still held means it runs. One
    /// still starting has no serial yet; it is told to stop once it has.
    private func waitUntilReleased(_ told: String?) throws {
        let deadline = ContinuousClock.now.advanced(by: stopWait)
        var stopped = told
        while holdsLock() {
            guard ContinuousClock.now < deadline else { throw EmulatorPowerError.stillRunning(avd: avd) }
            if let serial, serial != stopped {
                stopped = serial
                _ = try? adb.runAndWait(["-s", serial, "emu", "kill"])
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    private func holdsLock() -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".lock") }.contains { isHeld(folder.appendingPathComponent($0)) }
    }

    private func isHeld(_ file: URL) -> Bool {
        let fd = open(file.path, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return true }
        flock(fd, LOCK_UN)
        return false
    }
}

enum EmulatorPowerError: Error, Equatable, CustomStringConvertible {
    case stillRunning(avd: String)

    var description: String {
        switch self {
        case .stillRunning(let avd): "emulator \(avd) is still running; not erased"
        }
    }
}
