import BaguetteDevice
import Foundation

/// Simulators setup booted once and kept off as templates
/// (`SimMER Template - <type> - <OS>`). An instance is a clone of one
/// (`SimMER Instance - …`), booted for a lease and deleted after, so the
/// template is never booted again and nothing one user leaves reaches the
/// next. A clone of a booted-once template costs no extra disk and boots in
/// seconds.
final class SimulatorTemplates: Templates, @unchecked Sendable {
    static let templatePrefix = "SimMER Template - "
    static let instancePrefix = "SimMER Instance - "

    typealias Simctl = @Sendable ([String]) throws -> String

    private let simulators: any Simulators
    private let simctl: Simctl

    init(simulators: any Simulators, simctl: @escaping Simctl = SimulatorTemplates.xcrunSimctl) {
        self.simulators = simulators
        self.simctl = simctl
    }

    static func isInstance(named name: String) -> Bool { name.hasPrefix(instancePrefix) }

    var all: [Template] {
        simulators.all.filter { $0.name.hasPrefix(Self.templatePrefix) }.map {
            Template(id: $0.udid, platform: DeviceKind.Platform(runtime: $0.runtime), model: $0.deviceTypeName, os: $0.runtime)
        }
    }

    func create(from id: String) throws -> DeviceID {
        guard let template = simulators.all.first(where: { $0.udid == id && $0.name.hasPrefix(Self.templatePrefix) })
        else { throw TemplateError.unknown(id: id) }
        let name = Self.instancePrefix + template.name.dropFirst(Self.templatePrefix.count)
        let clone = try simctl(["clone", id, name]).trimmingCharacters(in: .whitespacesAndNewlines)
        do { _ = try simctl(["boot", clone]) }
        catch {
            _ = try? simctl(["delete", clone])
            throw error
        }
        return DeviceID(clone)
    }

    static let xcrunSimctl: Simctl = { arguments in
        try SimctlCapture.run(udid: arguments.last ?? "", arguments: ["simctl"] + arguments, timeout: 180).stdout
    }
}

/// A clone made for a lease, removed: shut down (one already off refuses,
/// which is no failure) and deleted with everything it wrote.
struct SimulatorRemoval: Removal {
    let udid: String
    var simctl: SimulatorTemplates.Simctl = SimulatorTemplates.xcrunSimctl

    func remove() throws {
        _ = try? simctl(["shutdown", udid])
        _ = try simctl(["delete", udid])
    }
}
