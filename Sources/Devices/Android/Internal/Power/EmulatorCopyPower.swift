import BaguetteDevice
import Foundation

/// A read-only copy of an AVD (`-read-only`, on a copy port) turned off. Its
/// writes live only in its scratch folder, so stopping it and removing that
/// folder leaves nothing behind; its AVD, the template others copy, is never
/// touched. Erased is the same: a copy is never reused. A stopped copy is
/// gone — a new lease starts a new one — so it can't be turned back on.
struct EmulatorCopyPower: Power, Removal {
    let serial: String
    let adb: AndroidTool
    let scratch: URL
    /// Whether the copy still runs: its console port still taken.
    var isRunning: @Sendable () -> Bool
    var stopWait: Duration = .seconds(30)

    init(serial: String, adb: AndroidTool, scratch: URL, isRunning: (@Sendable () -> Bool)? = nil) {
        self.serial = serial
        self.adb = adb
        self.scratch = scratch
        let port = Int(serial.dropFirst("emulator-".count)) ?? 0
        self.isRunning = isRunning ?? { !LocalPorts.inUse([port]).isEmpty }
    }

    /// Where the copy on this console port keeps its writes.
    static func scratch(port: Int) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("baguette-copies/\(port)")
    }

    func turnOn() throws { throw EmulatorCopyPowerError.notRestartable }

    func turnOff() throws {
        _ = try? adb.runAndWait(["-s", serial, "emu", "kill"])
        // Still exiting, it writes into its scratch folder; removed only once it has.
        let deadline = ContinuousClock.now.advanced(by: stopWait)
        while isRunning(), ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.25) }
        if FileManager.default.fileExists(atPath: scratch.path) { try FileManager.default.removeItem(at: scratch) }
    }

    func erase() throws { try turnOff() }

    func remove() throws { try turnOff() }
}

enum EmulatorCopyPowerError: Error, Equatable, CustomStringConvertible {
    case notRestartable

    var description: String { "a stopped copy can't be started again; create a new one from its template" }
}
