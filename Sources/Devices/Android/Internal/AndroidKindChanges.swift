import BaguetteDevice
import Foundation

/// An AVD made a template or a fixed device again, as `setup.sh
/// make-template` / `make-fixed` do. Template: its user data wiped, booted
/// cold once on a port no copy uses, saved as `simmer_clean`, stamped and
/// locked read-only (1–2 min and 2.5–4 GB). Fixed: that snapshot and stamp
/// removed, so it boots and is erased like any AVD.
struct AndroidKindChanges: KindChanges {
    /// The console port setup saves snapshots on; below every copy port.
    static let snapshotPort = 5590
    /// Disk a snapshot takes, above the floor, in GB.
    static let snapshotNeed = 5

    let emulator: URL?
    let adb: AndroidTool?
    var folder: @Sendable (String) -> URL = { AndroidSDKLocation.avdFolder(named: $0) }
    var running: @Sendable () -> [RunningEmulator] = { RunningEmulator.all() }
    var launch: @Sendable (URL, [String]) throws -> Void = { try DetachedLaunch.run($0, $1) }
    var shortfall: @Sendable (Int) -> String? = { KindChangeDisk.shortfall(need: $0) }
    var pause: @Sendable (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    /// How long a cold boot may take before the change gives up.
    var bootWait: TimeInterval = 600

    init(emulator: URL? = AndroidSDKLocation.emulator(), adb: AndroidTool? = AndroidTool.adb) {
        self.emulator = emulator
        self.adb = adb
    }

    private func power(_ avd: String, _ emulator: URL, _ adb: AndroidTool) -> EmulatorPower {
        EmulatorPower(avd: avd, emulator: emulator, adb: adb, folder: folder(avd), running: running, launch: launch)
    }

    func plan(_ id: String, to target: DeviceKindTarget) -> KindPlanOutcome {
        guard id.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil else { return .unknown }
        let dir = folder(id)
        guard let emulator, let adb,
              let ini = try? String(contentsOf: dir.appendingPathComponent("config.ini"), encoding: .utf8) else { return .unknown }
        let api = Self.api(inConfig: ini)
        let scope = "android:\(api)"
        let clean = dir.appendingPathComponent("snapshots/\(EmulatorPower.cleanSnapshot)")
        if SlimAVD.isSlim(id) {
            if target == .template, FileManager.default.fileExists(atPath: clean.path) { return .already }
            return .refused(.isSlim, "\(id) is a slim AVD: it is never fixed, and made only by make-slim")
        }
        let slim = SlimAVD.slim(of: id), slimDir = folder(slim)
        let hasSlim = slimDir != dir && FileManager.default.fileExists(atPath: slimDir.path)
        let mine = running().filter { $0.avd == id || (target == .fixed && hasSlim && $0.avd == slim) }
        if mine.contains(where: { AndroidDevice.copyPort(ofSerial: $0.serial) != nil }) {
            return .refused(.liveCopies, "copies of \(id) are running")
        }
        if !mine.isEmpty { return .refused(.booted, "\(id) is running (leased or in use)") }
        let power = power(id, emulator, adb)
        let stamp = dir.appendingPathComponent("\(EmulatorPower.cleanSnapshot).stamp")
        switch target {
        case .fixed:
            guard FileManager.default.fileExists(atPath: clean.path) else { return .already }
            return .plan(KindChangePlan(scope: scope) {
                try Self.writable(clean)
                try FileManager.default.removeItem(at: clean)
                try? FileManager.default.removeItem(at: stamp)
                guard hasSlim else { return "kind avd \(id) fixed" }
                try Self.removeAVD(slim, folder: slimDir)
                return "kind avd \(id) fixed (removed \(slim))"
            })
        case .template:
            if power.hasCleanSnapshot { return .already }
            if running().contains(where: { $0.serial == "emulator-\(Self.snapshotPort)" }) {
                return .refused(.busy, "port \(Self.snapshotPort) is in use by another snapshot")
            }
            if let short = shortfall(Self.snapshotNeed) { return .refused(.lowDisk, short) }
            return .plan(KindChangePlan(scope: scope) {
                try snapshot(id, dir: dir, power: power, emulator: emulator, adb: adb)
                return "kind avd \(id) template"
            })
        }
    }

    /// The API level of the AVD's system image (`system-images/android-36/…`).
    static func api(inConfig ini: String) -> String {
        guard let sysdir = AVDImage.value(of: "image.sysdir.1", inConfig: ini),
              let range = sysdir.range(of: "android-") else { return "" }
        return String(sysdir[range.upperBound...].prefix(while: \.isNumber))
    }

    /// Removes an AVD: its folder and the `<name>.ini` beside it.
    static func removeAVD(_ name: String, folder: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) {
            try writable(folder)
            try fm.removeItem(at: folder)
        }
        let ini = folder.deletingLastPathComponent().appendingPathComponent("\(name).ini")
        if fm.fileExists(atPath: ini.path) { try fm.removeItem(at: ini) }
    }

    /// Boots `avd` cold on the snapshot port, runs `booted` on it, saves it
    /// as `simmer_clean`, stamps and locks it, and saves its fingerprint.
    /// `wipe` first removes its user data, as a template made from scratch.
    func snapshot(_ avd: String, dir: URL, power: EmulatorPower, emulator: URL, adb: AndroidTool,
                  wipe: Bool = true, options: [String] = [], booted: (String) throws -> Void = { _ in }) throws {
        let fm = FileManager.default
        let snapshots = dir.appendingPathComponent("snapshots")
        if fm.fileExists(atPath: snapshots.path) { try Self.writable(snapshots) }
        for name in (wipe ? EmulatorPower.wiped : ["snapshots"]) + ["\(EmulatorPower.cleanSnapshot).stamp"] {
            let item = dir.appendingPathComponent(name)
            if fm.fileExists(atPath: item.path) { try fm.removeItem(at: item) }
        }
        let serial = "emulator-\(Self.snapshotPort)"
        try launch(emulator, ["-avd", avd, "-no-window", "-no-audio", "-no-boot-anim", "-port", "\(Self.snapshotPort)"] + options)
        let stop = { _ = try? adb.runAndWait(["-s", serial, "emu", "kill"]) }
        var didBoot = false
        let deadline = Date().addingTimeInterval(bootWait)
        while Date() < deadline {
            let out = (try? adb.runAndWait(["-s", serial, "shell", "getprop", "sys.boot_completed"])) ?? Data()
            if String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "1" { didBoot = true; break }
            pause(5)
        }
        guard didBoot else { stop(); throw AndroidKindChangeError.didNotBoot(avd: avd) }
        do { try booted(serial) } catch { stop(); throw error }
        pause(20)
        AVDFacts.save(of: serial, adb: adb, into: dir)
        do { _ = try adb.waiting(upTo: 300).runAndWait(["-s", serial, "emu", "avd", "snapshot", "save", EmulatorPower.cleanSnapshot]) }
        catch { stop(); throw error }
        stop()
        let released = Date().addingTimeInterval(60)
        while running().contains(where: { $0.serial == serial }) && Date() < released { pause(1) }
        try? fm.removeItem(at: snapshots.appendingPathComponent("default_boot"))
        let saved = snapshots.appendingPathComponent(EmulatorPower.cleanSnapshot)
        guard fm.fileExists(atPath: saved.path), let stamp = power.currentStamp else { throw AndroidKindChangeError.notSaved(avd: avd) }
        try stamp.write(to: dir.appendingPathComponent("\(EmulatorPower.cleanSnapshot).stamp"))
        try Self.readOnly(saved)
    }

    /// `chmod -R u+w`: setup locks a saved snapshot read-only.
    static func writable(_ root: URL) throws { try chmod(root) { $0 | 0o200 } }
    /// `chmod -R a-w`.
    static func readOnly(_ root: URL) throws { try chmod(root) { $0 & ~0o222 } }

    private static func chmod(_ root: URL, _ change: (Int) -> Int) throws {
        let fm = FileManager.default
        var paths = [root.path]
        if let walk = fm.enumerator(atPath: root.path) {
            for case let rel as String in walk { paths.append(root.appendingPathComponent(rel).path) }
        }
        // Parents before children when unlocking, children before parents when locking.
        let ordered = change(0o200) & 0o200 != 0 ? paths : paths.reversed()
        for path in ordered {
            let mode = (try fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0o644
            try fm.setAttributes([.posixPermissions: change(mode)], ofItemAtPath: path)
        }
    }
}

enum AndroidKindChangeError: Error, Equatable, CustomStringConvertible {
    case didNotBoot(avd: String)
    case notSaved(avd: String)
    case slimFailed(code: Int32, said: String)

    var description: String {
        switch self {
        case .didNotBoot(let avd): "\(avd) did not boot"
        case .notSaved(let avd): "snapshot of \(avd) not saved"
        case .slimFailed(let code, let said): "avdslim failed (exit \(code)): \(said)"
        }
    }
}
