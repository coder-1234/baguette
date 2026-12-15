import BaguetteDevice
import Foundation

/// An emulated foldable's hinge, through the emulator console
/// (`adb emu sensor get|set hinge-angle0`). The emulator switches its
/// display region itself as the angle crosses the closed posture, so
/// the stream follows on its own; there is no sweep to animate, a set
/// lands at once.
struct EmulatorHinge: Hinge {
    let serial: String
    let adb: AndroidTool
    private let sweeps = SweepWatchers()

    init(serial: String, adb: AndroidTool) {
        self.serial = serial
        self.adb = adb
    }

    func angle() -> HingeAngle? {
        guard let out = try? adb.runAndWait(["-s", serial, "emu", "sensor", "get", "hinge-angle0"]) else { return nil }
        return Self.parse(String(decoding: out, as: UTF8.self))
    }

    /// `hinge-angle0 = 180` — the console's line for the sensor.
    static func parse(_ text: String) -> HingeAngle? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "hinge-angle0",
                  let degrees = Double(parts[1].trimmingCharacters(in: .whitespaces)), degrees.isFinite
            else { continue }
            return HingeAngle(degrees: degrees)
        }
        return nil
    }

    /// Only the reading the page asks for; the emulator pushes no samples.
    func watch(onAngle: @escaping @Sendable (HingeAngle) -> Void) -> any HingeWatch {
        if let angle = angle() { onAngle(angle) }
        return NoHingeWatch()
    }

    func watchSweeps(onSweep: @escaping @Sendable (HingeSweepEvent) -> Void) -> any HingeWatch {
        sweeps.add(onSweep)
    }

    func fold(to degrees: Double, over duration: TimeInterval) throws {
        let value = degrees == degrees.rounded() ? String(Int(degrees)) : String(degrees)
        sweeps.send(.began(HingeSweep(from: degrees, to: degrees, duration: 0)))
        let reply: String
        do {
            reply = String(decoding: try adb.runAndWait(["-s", serial, "emu", "sensor", "set", "hinge-angle0", value]),
                           as: UTF8.self)
        } catch {
            sweeps.send(.ended(.rejected))
            throw HingeError.toolFailed(status: 1)
        }
        // The console answers `OK` or `KO: <reason>`, and adb exits 0 either way.
        guard !reply.contains("KO") else {
            sweeps.send(.ended(.rejected))
            throw HingeError.toolFailed(status: 1)
        }
        sweeps.send(.ended(.delivered))
    }

    func presentingPanel() -> IntegratedPanel? { nil }
}

private struct NoHingeWatch: HingeWatch {
    func cancel() {}
}

private final class SweepWatchers: @unchecked Sendable {
    private let lock = NSLock()
    private var watchers: [UUID: @Sendable (HingeSweepEvent) -> Void] = [:]

    func add(_ fn: @escaping @Sendable (HingeSweepEvent) -> Void) -> any HingeWatch {
        let id = UUID()
        lock.withLock { watchers[id] = fn }
        return SweepWatch { [weak self] in self?.lock.withLock { _ = self?.watchers.removeValue(forKey: id) } }
    }

    func send(_ event: HingeSweepEvent) {
        for fn in lock.withLock({ Array(watchers.values) }) { fn(event) }
    }
}

private struct SweepWatch: HingeWatch {
    let stop: @Sendable () -> Void
    func cancel() { stop() }
}
