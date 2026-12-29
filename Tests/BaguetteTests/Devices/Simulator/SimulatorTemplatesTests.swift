import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// Simulators setup booted once and kept off as templates, cloned per lease
/// and deleted after — with simctl stood in for.
@Suite("SimulatorTemplates")
struct SimulatorTemplatesTests {
    private final class Simctl: @unchecked Sendable {
        private let lock = NSLock()
        private var _runs: [[String]] = []
        var runs: [[String]] { lock.withLock { _runs } }
        var answer: ([String]) throws -> String = { _ in "" }
        func run(_ arguments: [String]) throws -> String {
            lock.withLock { _runs.append(arguments) }
            return try answer(arguments)
        }
    }

    private func simulator(_ udid: String, _ name: String, type: String = "iPhone 17 Pro",
                           runtime: String = "iOS 27.1") -> MockSimulator {
        let sim = MockSimulator()
        given(sim).udid.willReturn(udid)
        given(sim).name.willReturn(name)
        given(sim).deviceTypeName.willReturn(type)
        given(sim).runtime.willReturn(runtime)
        return sim
    }

    private func templates(_ sims: [MockSimulator], _ simctl: Simctl) -> SimulatorTemplates {
        let all = MockSimulators()
        given(all).all.willReturn(sims)
        return SimulatorTemplates(simulators: all, simctl: { try simctl.run($0) }, slimming: .off)
    }

    private static let slimSettings = Slimming.parse(Data("""
    {"enabled": true,
     "tools": {"iOS": {"name": "simslim", "version": "0.19.1", "path": "/opt/simslim", "profile": "/opt/p.json"}},
     "types": [{"platform": "iOS", "formFactor": "phone", "os": ["iOS 18."]}]}
    """.utf8))

    private func slimTemplates(_ simctl: Simctl, slimmer: Simctl, slimming: Slimming = slimSettings) -> SimulatorTemplates {
        let all = MockSimulators()
        given(all).all.willReturn([simulator("T1", "SimMER Template - iPhone 16 - iOS 18.6", type: "iPhone 16", runtime: "iOS 18.6")])
        return SimulatorTemplates(simulators: all, simctl: { try simctl.run($0) }, slimming: slimming,
                                  slimmer: { try slimmer.run($0) })
    }

    private func cloning() -> Simctl {
        let simctl = Simctl()
        simctl.answer = { $0.first == "clone" ? "NEW-UDID\n" : "" }
        return simctl
    }

    @Test func `should slim a new copy of a template on the slim list before it boots`() throws {
        let simctl = cloning(), slimmer = Simctl()

        _ = try slimTemplates(simctl, slimmer: slimmer).create(from: "T1")

        #expect(slimmer.runs == [["/opt/simslim", "on", "NEW-UDID", "--no-boot", "--profile", "/opt/p.json"]])
        #expect(simctl.runs.map(\.first) == ["clone", "boot"])
    }

    @Test func `should make a full copy when the lease asks for full`() throws {
        let simctl = cloning(), slimmer = Simctl()

        _ = try slimTemplates(simctl, slimmer: slimmer).create(from: "T1", variant: .full)

        #expect(slimmer.runs.isEmpty)
        #expect(simctl.runs.map(\.first) == ["clone", "boot"])
    }

    @Test func `should still boot the copy, full, when slimming it fails`() throws {
        struct Broke: Error {}
        let simctl = cloning(), slimmer = Simctl()
        slimmer.answer = { _ in throw Broke() }

        let id = try slimTemplates(simctl, slimmer: slimmer).create(from: "T1")

        #expect(id == "NEW-UDID")
        #expect(simctl.runs.map(\.first) == ["clone", "boot"])
    }

    @Test func `should make every copy full when slimming is switched off`() throws {
        let simctl = cloning(), slimmer = Simctl()

        _ = try slimTemplates(simctl, slimmer: slimmer, slimming: .off).create(from: "T1", variant: .slim)

        #expect(slimmer.runs.isEmpty)
    }

    @Test func `should slim only the copy, never the template it was made from`() throws {
        let simctl = cloning(), slimmer = Simctl()

        _ = try slimTemplates(simctl, slimmer: slimmer).create(from: "T1")

        #expect(!slimmer.runs.joined().contains("T1"))
    }

    @Test func `should list a template on the slim list as making slim copies, with its tool`() {
        let all = slimTemplates(Simctl(), slimmer: Simctl()).all

        #expect(all.first?.variant == .slim)
        #expect(all.first?.slimTool == "simslim@0.19.1")
    }

    @Test func `should list a template off the slim list as making full copies`() {
        #expect(slimTemplates(Simctl(), slimmer: Simctl(), slimming: .off).all.first?.variant == .full)
    }

    @Test func `should remove what a removed instance left in the shared temporary folder`() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let left = root.appendingPathComponent("com.apple.CoreSimulator.SimDevice.NEW-UDID")
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: left.appendingPathComponent("disabled.plist"))
        defer { try? FileManager.default.removeItem(at: root) }

        try SimulatorRemoval(udid: "NEW-UDID", simctl: { _ in "" }, leftovers: root).remove()

        #expect(!FileManager.default.fileExists(atPath: left.path))
    }

    @Test func `should offer only the simulators named as templates`() {
        let sims = [simulator("T1", "SimMER Template - iPhone 17 Pro - iOS 27.1"), simulator("S1", "iPhone 17 Pro")]

        let all = templates(sims, Simctl()).all

        #expect(all == [Template(id: "T1", platform: .iOS, model: "iPhone 17 Pro", os: "iOS 27.1")])
    }

    @Test func `should make an instance by cloning the template and booting the clone`() throws {
        let simctl = Simctl()
        simctl.answer = { $0.first == "clone" ? "NEW-UDID\n" : "" }
        let sims = [simulator("T1", "SimMER Template - iPhone 17 Pro - iOS 27.1")]

        let id = try templates(sims, simctl).create(from: "T1")

        #expect(id == "NEW-UDID")
        #expect(simctl.runs == [["clone", "T1", "SimMER Instance - iPhone 17 Pro - iOS 27.1"], ["boot", "NEW-UDID"]])
    }

    @Test func `should delete the clone when it fails to boot`() {
        struct Broke: Error {}
        let simctl = Simctl()
        simctl.answer = { args in
            if args.first == "boot" { throw Broke() }
            return args.first == "clone" ? "NEW-UDID\n" : ""
        }
        let sims = [simulator("T1", "SimMER Template - iPhone 17 Pro - iOS 27.1")]

        #expect(throws: Broke.self) { try templates(sims, simctl).create(from: "T1") }
        #expect(simctl.runs.last == ["delete", "NEW-UDID"])
    }

    @Test func `should refuse an instance of a simulator that isn't a template`() {
        let sims = [simulator("S1", "iPhone 17 Pro")]

        #expect(throws: TemplateError.unknown(id: "S1")) { try templates(sims, Simctl()).create(from: "S1") }
    }

    @Test func `should remove an instance by shutting it down and deleting it, even when it is already off`() throws {
        struct Off: Error {}
        let simctl = Simctl()
        simctl.answer = { if $0.first == "shutdown" { throw Off() }; return "" }

        try SimulatorRemoval(udid: "NEW-UDID", simctl: { try simctl.run($0) }).remove()

        #expect(simctl.runs == [["shutdown", "NEW-UDID"], ["delete", "NEW-UDID"]])
    }

    @Test func `should tell an instance from a template or a simulator of its own by its name`() {
        #expect(SimulatorTemplates.isInstance(named: "SimMER Instance - iPhone 17 Pro - iOS 27.1"))
        #expect(!SimulatorTemplates.isInstance(named: "SimMER Template - iPhone 17 Pro - iOS 27.1"))
        #expect(!SimulatorTemplates.isInstance(named: "iPhone 17 Pro"))
    }
}
