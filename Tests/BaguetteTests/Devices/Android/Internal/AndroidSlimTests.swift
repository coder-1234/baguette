import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// Android slim: a second AVD per type, `<name>_slim`, started with less
/// memory, made and removed per Mac, never fixed — folders real, the
/// emulator stood in for.
@Suite("AndroidSlim")
struct AndroidSlimTests {
    private final class Launches: @unchecked Sendable {
        private let lock = NSLock()
        private var _all: [[String]] = []
        var all: [[String]] { lock.withLock { _all } }
        func add(_ argv: [String]) { lock.withLock { _all.append(argv) } }
    }

    private static let slimList = Slimming.parse(Data(#"""
    {"enabled": true, "tools": {"android": {"name": "avdslim", "version": "1.0.20", "path": "/opt/avdslim"}},
     "types": [{"platform": "android", "os": ["Android 15"]}]}
    """#.utf8))

    private static let config = """
    AvdId = Simmer_API35
    avd.ini.displayname = Simmer_API35
    hw.ramSize = 2G
    hw.gpu.enabled = no
    hw.gpu.mode = auto
    image.sysdir.1 = system-images/android-35/google_apis/arm64-v8a/
    """

    private func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("slim-\(UUID())") }

    /// An AVD folder under `root`, a template when `clean`.
    @discardableResult
    private func avd(_ name: String, in root: URL, clean: Bool = true) throws -> URL {
        let folder = root.appendingPathComponent("\(name).avd")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("snapshots"), withIntermediateDirectories: true)
        try Data(Self.config.replacingOccurrences(of: "Simmer_API35", with: name).utf8).write(to: folder.appendingPathComponent("config.ini"))
        try Data("userdata".utf8).write(to: folder.appendingPathComponent("userdata-qemu.img"))
        try Data("path=\(folder.path)\ntarget=android-35\n".utf8).write(to: root.appendingPathComponent("\(name).ini"))
        if clean {
            let snapshot = folder.appendingPathComponent("snapshots/simmer_clean")
            try FileManager.default.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try Data("ram".utf8).write(to: snapshot.appendingPathComponent("ram.bin"))
            try Data("s".utf8).write(to: folder.appendingPathComponent("simmer_clean.stamp"))
            try AndroidKindChanges.readOnly(snapshot)
        }
        return folder
    }

    private func cleanUp(_ root: URL) {
        try? AndroidKindChanges.writable(root)
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: copies

    @Test func `should start a copy of a slim AVD with little memory, the host GPU and low-memory mode`() throws {
        let launches = Launches(), scratch = root()
        let copies = EmulatorCopies(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"), portsInUse: { [] },
                                    isClean: { _ in true }, scratch: { scratch.appendingPathComponent("\($0)") },
                                    launch: { _, argv, _ in launches.add(argv) })

        let slim = try copies.create(fromAVD: "Simmer_API35_slim")
        _ = try copies.create(fromAVD: "Simmer_API35")

        #expect(slim == "Simmer_API35_slim-5600")
        #expect(launches.all[0].suffix(5) == ["-memory", "1536", "-gpu", "host", "-lowram"])
        #expect(!launches.all[1].contains("-lowram"))
    }

    // MARK: templates

    private func templates(_ launches: Launches, avds: [String], slimming: Slimming = slimList) -> AndroidTemplates {
        let scratch = root()
        return AndroidTemplates(installedAVDs: { avds },
                                copies: EmulatorCopies(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                                       portsInUse: { [] }, isClean: { _ in true },
                                                       scratch: { scratch.appendingPathComponent("\($0)") },
                                                       launch: { _, argv, _ in launches.add(argv) }),
                                slimming: slimming, os: { _ in "Android 15" }, facts: { _ in AVDFacts(diskBytes: 7, fingerprint: [:]) })
    }

    @Test func `should list a slim AVD openly as slim with its full AVD as base type`() {
        let all = templates(Launches(), avds: ["Simmer_API35", "Simmer_API35_slim"]).all
        let full = all.first { $0.id == "Simmer_API35" }, slim = all.first { $0.id == "Simmer_API35_slim" }

        #expect(slim?.variant == .slim)
        #expect(slim?.slimTool == "avdslim@1.0.20")
        #expect(slim?.baseType == "Simmer_API35")
        #expect(slim?.variants == [.slim, .full])
        #expect(full?.variant == .full)
        #expect(full?.baseType == "Simmer_API35")
        #expect(full?.variants == [.slim, .full])
        #expect(full?.defaultVariant == .slim)
        #expect(full?.listing["diskBytes"] as? Int64 == 7)
        #expect(full?.listing["kind"] as? String == "template")
    }

    @Test func `should make a type full by default when it has no slim AVD or slimming is off`() {
        #expect(templates(Launches(), avds: ["Simmer_API35"]).all.first?.defaultVariant == .full)
        #expect(templates(Launches(), avds: ["Simmer_API35"]).all.first?.variants == [.full])
        let off = templates(Launches(), avds: ["Simmer_API35", "Simmer_API35_slim"], slimming: .off)
        #expect(off.all.first { $0.id == "Simmer_API35" }?.defaultVariant == .full)
    }

    @Test func `should start a slim copy from the slim AVD by default and a full one when asked for full`() throws {
        let launches = Launches()
        let templates = templates(launches, avds: ["Simmer_API35", "Simmer_API35_slim"])

        let slim = try templates.create(from: "Simmer_API35")
        let full = try templates.create(from: "Simmer_API35", variant: .full)
        let fromSlim = try templates.create(from: "Simmer_API35_slim", variant: .full)

        #expect(slim.raw.hasPrefix("Simmer_API35_slim-"))
        #expect(full.raw.hasPrefix("Simmer_API35-"))
        #expect(fromSlim.raw.hasPrefix("Simmer_API35-"))
    }

    @Test func `should start a full copy when slim is asked of a type without a slim AVD`() throws {
        let launches = Launches()

        let id = try templates(launches, avds: ["Simmer_API35"]).create(from: "Simmer_API35", variant: .slim)

        #expect(id.raw.hasPrefix("Simmer_API35-"))
        #expect(launches.all.first?.contains("-lowram") == false)
    }

    @Test func `should refuse a full copy of a slim AVD whose full AVD is gone`() {
        let templates = templates(Launches(), avds: ["Simmer_API35_slim"])

        #expect(throws: TemplateError.variantUnavailable(id: "Simmer_API35_slim", variant: .full)) {
            try templates.create(from: "Simmer_API35_slim", variant: .full)
        }
    }

    // MARK: devices

    private func device(_ serial: String, avd: String) -> AndroidDevice {
        AndroidDevice(attached: AdbListing.Entry(serial: serial, name: avd, reality: .emulated, state: .ready, model: "sdk"),
                      emulator: RunningEmulator(serial: serial, avd: avd, control: nil),
                      adb: AndroidTool(executable: URL(fileURLWithPath: "/sdk/platform-tools/adb")), emulatorTool: nil,
                      slimming: Self.slimList)
    }

    @Test func `should list a copy of a slim AVD as slim, naming the tool and its base type`() {
        let copy = device("emulator-5600", avd: "Simmer_API35_slim")

        #expect(copy.variant == .slim)
        #expect(copy.slimTool == "avdslim@1.0.20")
        #expect(copy.listingExtras["baseType"] as? String == "Simmer_API35")
        #expect(copy.listingExtras["role"] as? String == "instance")
    }

    @Test func `should list a copy of a full AVD as full`() {
        let copy = device("emulator-5602", avd: "Simmer_API35")

        #expect(copy.variant == .full)
        #expect(copy.slimTool == nil)
    }

    // MARK: facts

    @Test func `should read an AVD's disk use, system image and saved fingerprint`() throws {
        let root = root()
        defer { cleanUp(root) }
        let folder = try avd("Simmer_API35", in: root)
        try Data(#"{"playServices": "24.1", "appsHash": "abc"}"#.utf8).write(to: folder.appendingPathComponent(AVDFacts.fingerprintFile))

        let facts = AVDFacts.read(folder)

        #expect(facts.diskBytes > 0)
        #expect(facts.fingerprint["systemImage"] == "android-35/google_apis/arm64-v8a")
        #expect(facts.fingerprint["playServices"] == "24.1")
        #expect(facts.fingerprint["appsHash"] == "abc")
    }

    // MARK: kind changes

    private func kinds(_ root: URL, running: [RunningEmulator] = []) -> AndroidKindChanges {
        var c = AndroidKindChanges(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                   adb: AndroidTool(executable: URL(fileURLWithPath: "/sdk/platform-tools/adb")))
        c.folder = { root.appendingPathComponent("\($0).avd") }
        c.running = { running }
        c.shortfall = { _ in nil }
        c.launch = { _, _ in }
        return c
    }

    @Test func `should remove a template's slim AVD when it is made fixed, and say so`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)
        guard case .plan(let plan) = kinds(root).plan("Simmer_API35", to: .fixed) else { Issue.record("no plan"); return }

        let line = try plan.run()

        #expect(line == "kind avd Simmer_API35 fixed (removed Simmer_API35_slim)")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.avd").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.ini").path))
    }

    @Test func `should refuse to make fixed a template whose slim copies run`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)
        let copy = [RunningEmulator(serial: "emulator-5600", avd: "Simmer_API35_slim", control: nil)]

        guard case .refused(.liveCopies, _) = kinds(root, running: copy).plan("Simmer_API35", to: .fixed) else { Issue.record("copies"); return }
    }

    @Test func `should refuse to make a slim AVD fixed`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35_slim", in: root)

        guard case .refused(.isSlim, _) = kinds(root).plan("Simmer_API35_slim", to: .fixed) else { Issue.record("slim"); return }
    }

    // MARK: variant changes

    private func variants(_ root: URL, running: [RunningEmulator] = [], short: String? = nil,
                          slimming: Slimming = slimList) -> AndroidVariantChanges {
        var v = AndroidVariantChanges(kinds: kinds(root, running: running), slimming: slimming, os: { _ in "Android 15" })
        v.avdRoot = root
        v.kinds.shortfall = { _ in short }
        return v
    }

    @Test func `should refuse to make a slim AVD of a fixed device`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root, clean: false)

        guard case .refused(.isFixed, _) = variants(root).plan("Simmer_API35", .make(.slim)) else { Issue.record("fixed"); return }
    }

    @Test func `should refuse to make a slim AVD while the template runs, without the disk, or off the slim list`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        let own = [RunningEmulator(serial: "emulator-5554", avd: "Simmer_API35", control: nil)]

        guard case .refused(.booted, _) = variants(root, running: own).plan("Simmer_API35", .make(.slim)) else { Issue.record("booted"); return }
        guard case .refused(.lowDisk, _) = variants(root, short: "1 GB").plan("Simmer_API35", .make(.slim)) else { Issue.record("disk"); return }
        guard case .refused(.notSlimmable, _) = variants(root, slimming: .off).plan("Simmer_API35", .make(.slim)) else { Issue.record("list"); return }
    }

    @Test func `should answer already for a slim AVD made whole, and make it again when one was cut off half made`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root, clean: false)

        guard case .plan = variants(root).plan("Simmer_API35", .make(.slim)) else { Issue.record("half made"); return }
        cleanUp(root)
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)
        guard case .already = variants(root).plan("Simmer_API35", .make(.slim)) else { Issue.record("whole"); return }
    }

    @Test func `should name a type's full and slim AVDs for either of them`() {
        let v = variants(root())

        #expect(v.variants(of: "Simmer_API35") == ["Simmer_API35", "Simmer_API35_slim"])
        #expect(v.variants(of: "Simmer_API35_slim") == ["Simmer_API35", "Simmer_API35_slim"])
    }

    @Test func `should answer already when the slim AVD exists`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)

        guard case .already = variants(root).plan("Simmer_API35", .make(.slim)) else { Issue.record("already"); return }
    }

    @Test func `should write the slim AVD's config from the full one with its own name and small memory`() {
        let slim = AndroidVariantChanges.slimConfig(from: Self.config, base: "Simmer_API35")

        #expect(slim.contains("AvdId = Simmer_API35_slim"))
        #expect(slim.contains("avd.ini.displayname = Simmer_API35_slim"))
        #expect(slim.contains("hw.ramSize = 1536"))
        #expect(slim.contains("hw.gpu.enabled = yes"))
        #expect(slim.contains("hw.gpu.mode = host"))
        #expect(!slim.contains("2G"))
        #expect(slim.contains("image.sysdir.1 = system-images/android-35/google_apis/arm64-v8a/"))
    }

    @Test func `should try avdslim a second time before failing`() {
        struct Broke: Error {}
        let tries = Launches()

        #expect(throws: Broke.self) {
            try AndroidVariantChanges.twice(pause: { _ in }) { tries.add(["try"]); throw Broke() }
        }
        #expect(tries.all.count == 2)
    }

    @Test func `should leave no slim AVD behind after a failed make, once its emulator has stopped`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35_slim", in: root)
        let checks = Launches()
        var v = variants(root)
        v.kinds.pause = { _ in }
        v.kinds.running = {
            checks.add(["check"])
            return checks.all.count < 3 ? [RunningEmulator(serial: "emulator-5590", avd: "Simmer_API35_slim", control: nil)] : []
        }

        v.discard("Simmer_API35_slim")

        #expect(checks.all.count == 3)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.avd").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.ini").path))
    }

    @Test func `should remove a slim AVD and its disk`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)
        guard case .plan(let plan) = variants(root).plan("Simmer_API35", .remove(.slim)) else { Issue.record("no plan"); return }

        let line = try plan.run()

        #expect(line == "variant avd Simmer_API35_slim removed")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.avd").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.ini").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35.avd").path))
    }

    @Test func `should remove the full AVD when its slim one stays`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        try avd("Simmer_API35_slim", in: root)
        guard case .plan(let plan) = variants(root).plan("Simmer_API35_slim", .remove(.full)) else { Issue.record("no plan"); return }

        _ = try plan.run()

        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35.avd").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Simmer_API35_slim.avd").path))
    }

    @Test func `should refuse to remove the last AVD of a type, or one a lease uses`() throws {
        let root = root()
        defer { cleanUp(root) }
        try avd("Simmer_API35", in: root)
        let leased = [RunningEmulator(serial: "emulator-5600", avd: "Simmer_API35_slim", control: nil)]

        guard case .refused(.lastVariant, _) = variants(root).plan("Simmer_API35", .remove(.full)) else { Issue.record("last full"); return }
        guard case .unknown = variants(root).plan("Simmer_API35", .remove(.slim)) else { Issue.record("no slim"); return }
        try avd("Simmer_API35_slim", in: root)
        guard case .refused(.liveCopies, _) = variants(root, running: leased).plan("Simmer_API35", .remove(.slim)) else { Issue.record("leased"); return }
    }

    @Test func `should read a variant action from the request body`() {
        #expect(VariantAction.parse(Data(#"{"make": "slim"}"#.utf8)) == .make(.slim))
        #expect(VariantAction.parse(Data(#"{"remove": "full"}"#.utf8)) == .remove(.full))
        #expect(VariantAction.parse(Data(#"{"make": "full"}"#.utf8)) == nil)
        #expect(VariantAction.parse(Data(#"{}"#.utf8)) == nil)
    }
}
