import BaguetteDevice
import Foundation

/// Read-only copies of an AVD — several of one type on one Mac. Each starts
/// from the AVD's clean snapshot on a free even copy port (and the odd one
/// after, adb's), its control API on the port + 3000 with a token, and every
/// write it makes in a scratch folder of its own, emptied first, so a copy
/// never sees what an earlier one left. The AVD itself, the template, is
/// never written. Named `<AVD>-<port>`, as `AndroidDevices` lists it.
struct EmulatorCopies: Sendable {
    let emulator: URL
    /// The local ports something listens on, or adb lists, now.
    var portsInUse: @Sendable () -> Set<Int> = { LocalPorts.inUse(AndroidDevice.copyPorts.flatMap { [$0, $0 + 1] }) }
    /// Whether the AVD has a clean snapshot still current with the SDK.
    var isClean: @Sendable (String) -> Bool
    var scratch: @Sendable (Int) -> URL = { EmulatorCopyPower.scratch(port: $0) }
    var launch: @Sendable (URL, [String], [String: String]) throws -> Void = { try DetachedLaunch.run($0, $1, environment: $2) }
    /// Ports handed to copies still starting, which don't listen yet.
    private let claims = PortClaims()

    init(emulator: URL,
         portsInUse: (@Sendable () -> Set<Int>)? = nil,
         isClean: (@Sendable (String) -> Bool)? = nil,
         scratch: (@Sendable (Int) -> URL)? = nil,
         launch: (@Sendable (URL, [String], [String: String]) throws -> Void)? = nil) {
        self.emulator = emulator
        self.isClean = isClean ?? { avd in
            EmulatorPower(avd: avd, emulator: emulator, adb: AndroidTool(executable: emulator),
                          folder: AndroidSDKLocation.avdFolder(named: avd)).hasCleanSnapshot
        }
        if let portsInUse { self.portsInUse = portsInUse }
        if let scratch { self.scratch = scratch }
        if let launch { self.launch = launch }
    }

    /// Removes what copies that died without being removed (a crash, a
    /// killed baguette) left in their scratch folders; a running copy's stays.
    func sweep(root: URL = EmulatorCopyPower.scratch(port: 0).deletingLastPathComponent()) {
        let fm = FileManager.default
        let busy = portsInUse().union(claims.held)
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            guard let port = Int(name), !busy.contains(port) else { continue }
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
    }

    func create(fromAVD avd: String) throws -> DeviceID {
        guard isClean(avd) else { throw EmulatorCopiesError.notATemplate(avd: avd) }
        guard let port = claims.claim(free: portsInUse()) else { throw EmulatorCopiesError.noFreePort }
        sweep(root: scratch(port).deletingLastPathComponent())
        let folder = scratch(port)
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try launch(emulator, ["-avd", avd, "-read-only", "-snapshot", EmulatorPower.cleanSnapshot, "-no-snapshot-save",
                              "-no-window", "-no-audio", "-port", "\(port)", "-grpc", "\(port + 3000)", "-grpc-use-token"]
                              + (SlimAVD.isSlim(avd) ? SlimAVD.options : []),
                   ["ANDROID_TMP": folder.path])
        return DeviceID("\(avd)-\(port)")
    }
}

/// A copy port handed out is held two minutes — longer than a copy takes
/// to start listening on it — so two copies made at once never share one.
private final class PortClaims: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed: [Int: ContinuousClock.Instant] = [:]
    private let hold: Duration = .seconds(120)

    var held: Set<Int> {
        lock.withLock { Set(claimed.filter { ContinuousClock.now - $0.value < hold }.keys) }
    }

    func claim(free busy: Set<Int>) -> Int? {
        lock.withLock {
            let now = ContinuousClock.now
            claimed = claimed.filter { now - $0.value < hold }
            guard let port = AndroidDevice.copyPorts.first(where: {
                claimed[$0] == nil && !busy.contains($0) && !busy.contains($0 + 1)
            }) else { return nil }
            claimed[port] = now
            return port
        }
    }
}

enum EmulatorCopiesError: Error, Equatable, CustomStringConvertible {
    case notATemplate(avd: String)
    case noFreePort

    var description: String {
        switch self {
        case .notATemplate(let avd): "\(avd) has no current clean snapshot to copy; run setup to save one"
        case .noFreePort: "every emulator copy port is in use"
        }
    }
}
