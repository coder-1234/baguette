import BaguetteDevice
import Foundation

/// Simulators setup booted once and kept off as templates
/// (`SimMER Template - <type> - <OS>`). An instance is a clone of one
/// (`SimMER Instance - …`), booted for a lease and deleted after, so the
/// template is never booted again and nothing one user leaves reaches the
/// next. A clone of a booted-once template costs no extra disk and boots in
/// seconds.
///
/// A slim instance is slimmed between clone and boot: the setting simslim
/// writes is keyed by UDID, so a clone never inherits it from its template.
final class SimulatorTemplates: Templates, @unchecked Sendable {
    static let templatePrefix = "SimMER Template - "
    static let instancePrefix = "SimMER Instance - "

    typealias Simctl = @Sendable ([String]) throws -> String
    /// Runs the slimming tool, its path first.
    typealias Slimmer = @Sendable ([String]) throws -> String

    private let simulators: any Simulators
    private let simctl: Simctl
    private let slimming: Slimming
    private let slimmer: Slimmer

    init(simulators: any Simulators, simctl: @escaping Simctl = SimulatorTemplates.xcrunSimctl,
         slimming: Slimming = .standard, slimmer: @escaping Slimmer = SimulatorTemplates.hostSlimmer) {
        self.simulators = simulators
        self.simctl = simctl
        self.slimming = slimming
        self.slimmer = slimmer
    }

    static func isInstance(named name: String) -> Bool { name.hasPrefix(instancePrefix) }

    var all: [Template] {
        simulators.all.filter { $0.name.hasPrefix(Self.templatePrefix) }.map {
            let template = Template(id: $0.udid, platform: DeviceKind.Platform(runtime: $0.runtime), model: $0.deviceTypeName, os: $0.runtime)
            guard slimming.allows(template) else { return template }
            return Template(id: template.id, platform: template.platform, model: template.model, os: template.os,
                            variant: .slim, slimTool: slimming.tool(for: template.platform)?.label)
        }
    }

    func create(from id: String, variant: Variant?) throws -> DeviceID {
        guard let template = simulators.all.first(where: { $0.udid == id && $0.name.hasPrefix(Self.templatePrefix) }),
              let listed = all.first(where: { $0.id == id })
        else { throw TemplateError.unknown(id: id) }
        let name = Self.instancePrefix + template.name.dropFirst(Self.templatePrefix.count)
        let clone = try simctl(["clone", id, name]).trimmingCharacters(in: .whitespacesAndNewlines)
        if (variant ?? listed.variant) == .slim, listed.variant == .slim { slim(clone, platform: listed.platform) }
        do { _ = try simctl(["boot", clone]) }
        catch {
            _ = try? simctl(["delete", clone])
            throw error
        }
        return DeviceID(clone)
    }

    /// A copy that can't be slimmed still boots, full, so the lease gets a device.
    private func slim(_ clone: String, platform: DeviceKind.Platform) {
        guard let tool = slimming.tool(for: platform) else { return }
        var arguments = [tool.path, "on", clone, "--no-boot"]
        if let profile = tool.profile { arguments += ["--profile", profile] }
        do { _ = try slimmer(arguments) }
        catch {
            FileHandle.standardError.write(Data("warning: \(tool.label) couldn't slim \(clone); it comes up full: \(error)\n".utf8))
        }
    }

    static let xcrunSimctl: Simctl = { arguments in
        try SimctlCapture.run(udid: arguments.last ?? "", arguments: ["simctl"] + arguments, timeout: 180).stdout
    }

    static let hostSlimmer: Slimmer = { arguments in
        try SimctlCapture.run(udid: arguments.dropFirst(2).first ?? "", arguments: Array(arguments.dropFirst()),
                              xcrun: URL(fileURLWithPath: arguments.first ?? ""), timeout: 30).stdout
    }
}

/// A clone made for a lease, removed: shut down (one already off refuses,
/// which is no failure) and deleted with everything it wrote, including
/// what launchd_sim kept for it in the shared temporary folder.
struct SimulatorRemoval: Removal {
    let udid: String
    var simctl: SimulatorTemplates.Simctl = SimulatorTemplates.xcrunSimctl
    var leftovers: URL = SlimMarks.standardRoot

    func remove() throws {
        _ = try? simctl(["shutdown", udid])
        _ = try simctl(["delete", udid])
        try? FileManager.default.removeItem(at: SlimMarks(root: leftovers).folder(udid: udid))
    }
}
