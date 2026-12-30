import BaguetteDevice
import Foundation

/// A type's slim AVD made or removed on this Mac, and its full AVD removed,
/// as `setup.sh make-slim` / `remove-variant` ask. Make: `<name>_slim` from
/// the full template — the same system image and config with less memory,
/// its user data an APFS clone — booted cold with the slim options, slimmed
/// by avdslim, saved, stamped and locked (2–3 min). Remove: the AVD and its
/// disk. Only this Mac is checked: the fleet is SimMER's to weigh.
struct AndroidVariantChanges: VariantChanges {
    /// Disk the slim AVD takes, above the floor, in GB.
    static let slimNeed = 4

    var kinds: AndroidKindChanges
    let slimming: Slimming
    let os: @Sendable (String) -> String?
    /// Where AVD folders and their `.ini` files are.
    var avdRoot: URL = AndroidSDKLocation.avdFolder(named: "x").deletingLastPathComponent()
    /// Runs avdslim on a booted serial; throws when it fails.
    var runSlimTool: @Sendable (Slimming.Tool, String) throws -> Void = AndroidVariantChanges.avdslim

    init(kinds: AndroidKindChanges = AndroidKindChanges(), slimming: Slimming = .standard,
         os: @escaping @Sendable (String) -> String? = { AVDImage.os(ofAVD: $0) }) {
        self.kinds = kinds
        self.slimming = slimming
        self.os = os
    }

    private func exists(_ avd: String) -> Bool {
        FileManager.default.fileExists(atPath: kinds.folder(avd).appendingPathComponent("config.ini").path)
    }

    private func isTemplate(_ avd: String) -> Bool {
        let dir = kinds.folder(avd)
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("snapshots/\(EmulatorPower.cleanSnapshot)").path)
            && FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(EmulatorPower.cleanSnapshot).stamp").path)
    }

    /// Why `avd` is in use: its own emulator runs, or copies of it do.
    private func inUse(_ avd: String) -> KindPlanOutcome? {
        let mine = kinds.running().filter { $0.avd == avd }
        if mine.contains(where: { AndroidDevice.copyPort(ofSerial: $0.serial) != nil }) {
            return .refused(.liveCopies, "copies of \(avd) are running (leased)")
        }
        return mine.isEmpty ? nil : .refused(.booted, "\(avd) is running (leased or in use)")
    }

    func variants(of id: String) -> [String] {
        let base = SlimAVD.base(of: id)
        return [base, SlimAVD.slim(of: base)]
    }

    func plan(_ id: String, _ action: VariantAction) -> KindPlanOutcome {
        guard id.range(of: "^[A-Za-z0-9_.-]+$", options: .regularExpression) != nil, exists(id),
              let emulator = kinds.emulator, let adb = kinds.adb,
              let ini = try? String(contentsOf: kinds.folder(id).appendingPathComponent("config.ini"), encoding: .utf8)
        else { return .unknown }
        let base = SlimAVD.base(of: id), slim = SlimAVD.slim(of: base)
        let scope = "android:\(AndroidKindChanges.api(inConfig: ini))"
        switch action {
        case .make:
            guard exists(base) else { return .unknown }
            guard isTemplate(base) else { return .refused(.isFixed, "\(base) is a fixed device: always full") }
            if isTemplate(slim) { return .already }
            guard let tool = slimming.tool(for: .android),
                  slimming.allows(Template(id: base, platform: .android, model: base, os: os(base))) else {
                return .refused(.notSlimmable, "\(base) is not on this Mac's slim list, or avdslim isn't installed")
            }
            if let using = inUse(base), case .refused(.booted, _) = using { return using }
            if kinds.running().contains(where: { $0.serial == "emulator-\(AndroidKindChanges.snapshotPort)" }) {
                return .refused(.busy, "port \(AndroidKindChanges.snapshotPort) is in use by another snapshot")
            }
            if let short = kinds.shortfall(Self.slimNeed) { return .refused(.lowDisk, short) }
            return .plan(KindChangePlan(scope: scope) {
                try make(slim, from: base, tool: tool, emulator: emulator, adb: adb)
                return "variant avd \(slim) made from \(base) (\(tool.label))"
            })
        case .remove(let variant):
            let target = variant == .slim ? slim : base, other = variant == .slim ? base : slim
            guard exists(target) else { return .unknown }
            guard exists(other) else { return .refused(.lastVariant, "\(target) is the only AVD of \(base) on this Mac") }
            if variant == .full, !isTemplate(base) { return .refused(.isFixed, "\(base) is a fixed device") }
            if let using = inUse(target) { return using }
            return .plan(KindChangePlan(scope: scope) {
                try AndroidKindChanges.removeAVD(target, folder: kinds.folder(target))
                return "variant avd \(target) removed"
            })
        }
    }

    /// `config.ini` of the full AVD, renamed and given the slim memory and GPU.
    static func slimConfig(from config: String, base: String) -> String {
        let slim = SlimAVD.slim(of: base)
        var set: [String: String] = ["AvdId": slim, "avd.ini.displayname": slim,
                                     "hw.ramSize": "1536", "hw.gpu.enabled": "yes", "hw.gpu.mode": "host"]
        var lines: [String] = []
        for line in config.split(whereSeparator: \.isNewline).map(String.init) {
            let key = line.split(separator: "=", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if let value = set.removeValue(forKey: key) { lines.append("\(key) = \(value)") } else { lines.append(line) }
        }
        lines += set.keys.sorted().map { "\($0) = \(set[$0]!)" }
        return lines.joined(separator: "\n") + "\n"
    }

    private func make(_ slim: String, from base: String, tool: Slimming.Tool, emulator: URL, adb: AndroidTool) throws {
        let fm = FileManager.default
        let from = kinds.folder(base), dir = kinds.folder(slim)
        do {
            if fm.fileExists(atPath: dir.path) { discard(slim) }
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let config = try String(contentsOf: from.appendingPathComponent("config.ini"), encoding: .utf8)
            try Data(Self.slimConfig(from: config, base: base).utf8).write(to: dir.appendingPathComponent("config.ini"))
            // copyItem clones on APFS: the slim AVD shares the full one's blocks until it writes.
            let userdata = from.appendingPathComponent("userdata-qemu.img")
            if fm.fileExists(atPath: userdata.path) {
                try fm.copyItem(at: userdata, to: dir.appendingPathComponent("userdata-qemu.img"))
            }
            let baseIni = (try? String(contentsOf: from.deletingLastPathComponent().appendingPathComponent("\(base).ini"),
                                       encoding: .utf8)) ?? ""
            let target = baseIni.split(whereSeparator: \.isNewline).first { $0.hasPrefix("target=") }.map(String.init)
            let ini = ["avd.ini.encoding=UTF-8", "path=\(dir.path)", "path.rel=avd/\(slim).avd", target ?? ""]
                .filter { !$0.isEmpty }.joined(separator: "\n") + "\n"
            try Data(ini.utf8).write(to: dir.deletingLastPathComponent().appendingPathComponent("\(slim).ini"))
            let power = EmulatorPower(avd: slim, emulator: emulator, adb: adb, folder: dir,
                                      running: kinds.running, launch: kinds.launch)
            try kinds.snapshot(slim, dir: dir, power: power, emulator: emulator, adb: adb, wipe: false,
                               options: SlimAVD.options) { serial in
                try Self.twice(pause: kinds.pause) { try runSlimTool(tool, serial) }
            }
        } catch {
            discard(slim)
            throw error
        }
    }

    /// avdslim now and then fails on a fresh boot; a second go after a pause passes.
    static func twice(pause: (TimeInterval) -> Void, _ body: () throws -> Void) throws {
        do { try body() } catch {
            pause(10)
            try body()
        }
    }

    /// Removes a half-made slim AVD once its emulator has stopped (up to
    /// a minute): one still running writes its folder back.
    func discard(_ slim: String) {
        var waited = 0
        while waited < 60, kinds.running().contains(where: { $0.avd == slim }) { kinds.pause(1); waited += 1 }
        try? AndroidKindChanges.removeAVD(slim, folder: kinds.folder(slim))
    }

    /// `avdslim on --skip=location --keep=<messages> <serial>`: keeps location
    /// , SMS and the Camera app working; everything else it would switch off, off.
    static func avdslim(_ tool: Slimming.Tool, _ serial: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool.path)
        process.arguments = ["on", "--skip=location", "--keep=com.google.android.apps.messaging",
                             "--keep=com.android.camera2", serial]
        var environment = ProcessInfo.processInfo.environment
        if let adb = AndroidTool.adb?.executable.deletingLastPathComponent().path {
            environment["PATH"] = adb + ":" + (environment["PATH"] ?? "/usr/bin:/bin")
        }
        process.environment = environment
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("avdslim-\(serial)-\(UUID()).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: log) }
        let said = try FileHandle(forWritingTo: log)
        defer { try? said.close() }
        process.standardOutput = said
        process.standardError = said
        try process.run()
        let deadline = Date().addingTimeInterval(600)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 1) }
        let last = { String((try? String(contentsOf: log, encoding: .utf8))?.split(whereSeparator: \.isNewline).suffix(3)
            .joined(separator: " | ") ?? "") }
        if process.isRunning { process.terminate(); throw AndroidKindChangeError.slimFailed(code: -1, said: last()) }
        guard process.terminationStatus == 0 else {
            throw AndroidKindChangeError.slimFailed(code: process.terminationStatus, said: last())
        }
    }
}
