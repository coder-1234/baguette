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
        return SimulatorTemplates(simulators: all, simctl: { try simctl.run($0) })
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
