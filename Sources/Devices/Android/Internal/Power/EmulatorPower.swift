import BaguetteDevice
import Foundation

/// An emulator turned on and off. On: its AVD started headless, as
/// `baguette boot` starts a simulator — no window, no audio — and left
/// running after baguette exits. Off: its console told to stop
/// (`adb emu kill`); an emulator that isn't running stays as it is.
/// Erased: off, then its user data, cache and snapshots removed from the
/// AVD folder, so the next start copies a fresh `userdata.img` and boots
/// cold instead of restoring what the last user left.
struct EmulatorPower: Power {
    /// What a boot writes over the AVD's own image; the emulator makes
    /// each again from the image when it is missing.
    static let wiped = ["userdata-qemu.img", "userdata-qemu.img.qcow2", "cache.img", "cache.img.qcow2", "snapshots"]

    let avd: String
    /// adb's serial while it runs; nil when it is off.
    let serial: String?
    let emulator: URL
    let adb: AndroidTool
    var folder: URL
    /// How long a stopped emulator may take to let go of its AVD.
    var stopWait: Duration = .seconds(30)
    var launch: @Sendable (URL, [String]) throws -> Void = { try DetachedLaunch.run($0, $1) }

    func turnOn() throws {
        try launch(emulator, ["-avd", avd, "-no-window", "-no-audio"])
    }

    func turnOff() throws {
        guard let serial else { return }
        _ = try adb.runAndWait(["-s", serial, "emu", "kill"])
    }

    func erase() throws {
        try turnOff()
        try waitUntilReleased()
        let fm = FileManager.default
        for name in Self.wiped {
            let item = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: item.path) { try fm.removeItem(at: item) }
        }
    }

    /// A running emulator holds `*.lock` files in its AVD folder; wiping
    /// under it would corrupt the image it still writes to.
    private func waitUntilReleased() throws {
        let deadline = ContinuousClock.now.advanced(by: stopWait)
        while holdsLock() {
            guard ContinuousClock.now < deadline else { throw EmulatorPowerError.stillRunning(avd: avd) }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    private func holdsLock() -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasSuffix(".lock") }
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
