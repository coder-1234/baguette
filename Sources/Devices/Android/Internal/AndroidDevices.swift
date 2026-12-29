import BaguetteDevice
import Foundation

/// The Android family as a source of `Devices`: every emulator and phone
/// `adb devices -l` lists, and every installed AVD that isn't running (off).
/// Listing spawns adb and the emulator tool (~25 ms), so the last listing
/// answers and a stale one is read again behind (`RecentListing`). An emulator is named by its AVD — the same across
/// boots, as a simulator's UDID — a phone by its serial. A Mac without adb has
/// none. Design: docs/features/android/design.md.
final class AndroidDevices: Devices, @unchecked Sendable {
    private let adb: AndroidTool?
    private let emulator: URL?
    private let runningEmulators: @Sendable () -> [RunningEmulator]
    private let installedAVDs: @Sendable () -> [String]
    private var listing: RecentListing<AndroidDevice>!

    init(adb: AndroidTool? = AndroidTool.adb,
         emulator: URL? = AndroidSDKLocation.emulator(),
         runningEmulators: @escaping @Sendable () -> [RunningEmulator] = { RunningEmulator.all() },
         installedAVDs: @escaping @Sendable () -> [String] = {
             (AndroidTool.emulator.flatMap { try? $0.runAndWait(["-list-avds"]) })
                 .map { AVDListing.names(in: String(decoding: $0, as: UTF8.self)) } ?? []
         },
         clock: @escaping @Sendable () -> Date = Date.init,
         refresh: @escaping RecentListing<AndroidDevice>.Refresh = { work in
             DispatchQueue.global(qos: .utility).async(execute: work)
         }) {
        self.adb = adb
        self.emulator = emulator
        self.runningEmulators = runningEmulators
        self.installedAVDs = installedAVDs
        listing = RecentListing(clock: clock, refresh: refresh) { [unowned self] in read() }
    }

    var all: [any Device] { listing.items }

    /// Every device adb and the emulator tool know now; nil when adb fails.
    private func read() -> [AndroidDevice]? {
        guard let adb else { return [] }
        guard let listing = try? adb.runAndWait(["devices", "-l"]) else { return nil }
        let running = runningEmulators()
        let attached = AdbListing.entries(in: String(decoding: listing, as: UTF8.self)).compactMap { entry -> AndroidDevice? in
            let named = running.first { $0.serial == entry.serial } ?? Self.asked(adb, entry.serial)
            // An emulator whose AVD isn't known yet (early in its boot, or its
            // console too slow to answer) is left out: its AVD names it moments
            // later, and listed by its port it would be a second device that
            // outlives the boot. Its AVD stays listed as off until then.
            if entry.serial.hasPrefix("emulator-"), named == nil { return nil }
            return AndroidDevice(attached: Self.booting(adb, entry), emulator: named,
                                 adb: adb, emulatorTool: emulator)
        }
        // A copy runs read-only beside its AVD, which stays off as the template.
        let on = Set(attached.filter { !$0.isCopy }.compactMap(\.avd))
        let off = installedAVDs().filter { !on.contains($0) }.map {
            AndroidDevice(off: $0, adb: adb, emulatorTool: emulator)
        }
        return attached + off
    }

    func find(id: DeviceID) throws -> (any Device)? {
        all.first { $0.id == id }
    }

    /// An emulator adb can reach before Android has booted — installs there
    /// fail "device is still booting" — so it is starting until it has.
    private static func booting(_ adb: AndroidTool, _ entry: AdbListing.Entry) -> AdbListing.Entry {
        guard entry.reality == .emulated, entry.state == .ready else { return entry }
        let answer = (try? adb.runAndWait(["-s", entry.serial, "shell", "getprop", "sys.boot_completed"]))
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
        return answer == "1" ? entry
            : AdbListing.Entry(serial: entry.serial, name: entry.name, reality: entry.reality,
                               state: .starting, model: entry.model)
    }

    /// An emulator with no discovery file, its AVD asked of its console, so
    /// it keeps its AVD's name rather than a port adb may give another one.
    private static func asked(_ adb: AndroidTool, _ serial: String) -> RunningEmulator? {
        guard serial.hasPrefix("emulator-"),
              let answer = try? adb.runAndWait(["-s", serial, "emu", "avd", "name"]),
              let avd = String(decoding: answer, as: UTF8.self)
                  .split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces),
              !avd.isEmpty, avd.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) })
        else { return nil }
        return RunningEmulator(serial: serial, avd: avd, control: nil)
    }
}

/// An Android emulator or phone as a `Device`. The one place deciding what an
/// Android device can do: an emulator can be turned on and off; one whose
/// control API answers also has its screen and touchscreen through it, and
/// its buttons and keys through adb. A phone, nothing yet.
struct AndroidDevice: Device, BootIdentified, VariantDescribed, ListingExtras {
    let id: DeviceID
    let name: String
    let state: DeviceState
    let kind: DeviceKind
    /// The emulator's AVD; nil for a phone.
    let avd: String?
    /// A read-only copy of its AVD, started on a copy port and named by it.
    let isCopy: Bool

    /// The even console ports read-only copies run on; any other port is the AVD itself.
    static let copyPorts = stride(from: 5600, through: 5680, by: 2)

    static func copyPort(ofSerial serial: String) -> Int? {
        guard serial.hasPrefix("emulator-"), let port = Int(serial.dropFirst("emulator-".count)),
              copyPorts.contains(port) else { return nil }
        return port
    }
    private let serial: String?
    private let emulator: RunningEmulator?
    private let adb: AndroidTool
    private let emulatorTool: URL?

    /// A device adb lists: an emulator by its AVD when its discovery file names
    /// one, anything else by its serial.
    private let slimming: Slimming

    /// Slim when it is a `_slim` AVD or a copy of one.
    var variant: Variant { avd.map(SlimAVD.isSlim) == true ? .slim : .full }
    var slimTool: String? { variant == .slim ? slimming.tool(for: .android)?.label : nil }

    /// An emulator's base type, role (template, fixed, instance) and the
    /// AVD's fingerprint and disk use; nothing for a phone.
    var listingExtras: [String: Any] {
        guard let avd else { return [:] }
        let folder = AndroidSDKLocation.avdFolder(named: avd)
        let template = FileManager.default.fileExists(atPath: folder.appendingPathComponent("snapshots/\(EmulatorPower.cleanSnapshot)").path)
        var extras: [String: Any] = ["baseType": SlimAVD.base(of: avd),
                                     "role": isCopy ? "instance" : (template ? "template" : "fixed")]
        if FileManager.default.fileExists(atPath: folder.path) {
            let facts = AVDFacts.read(folder)
            extras["fingerprint"] = facts.fingerprint
            extras["diskBytes"] = facts.diskBytes
        }
        return extras
    }

    init(attached entry: AdbListing.Entry, emulator: RunningEmulator?, adb: AndroidTool, emulatorTool: URL?,
         slimming: Slimming = .standard) {
        self.slimming = slimming
        let copy = emulator == nil ? nil : Self.copyPort(ofSerial: entry.serial)
        id = DeviceID(emulator.map { avd in copy.map { "\(avd.avd)-\($0)" } ?? avd.avd } ?? entry.serial)
        isCopy = copy != nil
        name = emulator?.avd ?? entry.name
        state = entry.state
        kind = DeviceKind(platform: .android, reality: entry.reality, model: emulator?.avd ?? entry.model,
                          os: (emulator?.avd).flatMap(AVDImage.os(ofAVD:)))
        avd = emulator?.avd
        serial = entry.serial
        self.emulator = emulator
        self.adb = adb
        self.emulatorTool = emulatorTool
    }

    /// An installed AVD that isn't running.
    init(off avd: String, adb: AndroidTool, emulatorTool: URL?, slimming: Slimming = .standard) {
        self.slimming = slimming
        id = DeviceID(avd)
        isCopy = false
        name = avd
        state = .off
        kind = DeviceKind(platform: .android, reality: .emulated, model: avd, os: AVDImage.os(ofAVD: avd))
        self.avd = avd
        serial = nil
        emulator = nil
        self.adb = adb
        self.emulatorTool = emulatorTool
    }

    /// Each emulator start writes a new control token, so it names the boot.
    var boot: String {
        [serial ?? "", emulator?.control.map { "\($0.port):\($0.token)" } ?? ""].joined(separator: "|")
    }

    var abilities: Abilities {
        var abilities = Abilities(device: name)
        if let avd, let emulatorTool {
            let adb = adb
            if isCopy, let serial, let port = Self.copyPort(ofSerial: serial) {
                let copy = EmulatorCopyPower(serial: serial, adb: adb, scratch: EmulatorCopyPower.scratch(port: port))
                abilities.register(.power) { copy }
                abilities.register(.removal) { copy }
            } else {
                abilities.register(.power) { EmulatorPower(avd: avd, emulator: emulatorTool, adb: adb,
                                                           folder: AndroidSDKLocation.avdFolder(named: avd)) }
            }
        }
        guard let emulator, let serial else { return abilities }
        // The screen and touchscreen through the control API, when the
        // emulator has one — the touchscreen made when the first role asks,
        // its screen's size and density asked of adb once; buttons, keys and
        // typing through adb, which reaches every Android device.
        let adb = adb
        let keys = AdbKeys(serial: serial, adb: adb)
        let input = emulator.control == nil ? nil
            : OneInput { EmulatorInput.reaching(emulator, serial: serial, adb: adb) }
        if input != nil {
            abilities.register(.screen) { EmulatorScreen(emulator: emulator, screen: adb.screenPixels(of: serial)) }
        }
        if let input { abilities.register(.touch) { input.value } }
        abilities.register(.buttons) { keys.buttons }
        abilities.register(.key) { keys }
        if let input { abilities.register(.scroll) { input.value } }
        abilities.register(.typing) { keys }
        abilities.register(.logs) { AndroidLogStream(serial: serial, adb: adb) }
        abilities.register(.packages) { AdbPackages(serial: serial, adb: adb) }
        abilities.register(.shell) { SubprocessShell.android(serial: serial, adb: adb.executable) }
        abilities.register(.files) { AndroidFiles(serial: serial, adb: adb.executable) }
        if let avd, AVDScreen.hasHinge(ofAVD: avd) {
            abilities.register(.hinge) { EmulatorHinge(serial: serial, adb: adb) }
        }
        return abilities
    }
}
