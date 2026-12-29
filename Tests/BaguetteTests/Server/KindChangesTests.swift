import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// A simulator made a template or a fixed device again, as setup's
/// make-template / make-fixed do — with simctl stood in for.
@Suite("SimulatorKindChanges")
struct SimulatorKindChangesTests {
    private final class Simctl: @unchecked Sendable {
        private let lock = NSLock()
        private var _runs: [[String]] = []
        var runs: [[String]] { lock.withLock { _runs } }
        func run(_ arguments: [String]) throws -> String { lock.withLock { _runs.append(arguments) }; return "" }
    }

    private func simulator(_ udid: String, _ name: String, state: SimulatorState = .shutdown) -> MockSimulator {
        let sim = MockSimulator()
        given(sim).udid.willReturn(udid)
        given(sim).name.willReturn(name)
        given(sim).state.willReturn(state)
        given(sim).runtime.willReturn("iOS 18.6")
        return sim
    }

    private func changes(_ sims: [MockSimulator], _ simctl: Simctl) -> SimulatorKindChanges {
        let all = MockSimulators()
        given(all).all.willReturn(sims)
        return SimulatorKindChanges(simulators: all, simctl: { try simctl.run($0) }, settle: {})
    }

    private func plan(_ outcome: KindPlanOutcome) throws -> KindChangePlan {
        guard case .plan(let plan) = outcome else { throw CancellationError() }
        return plan
    }

    @Test func `should make a template: erased, renamed, booted once and shut down`() throws {
        let simctl = Simctl()
        let plan = try plan(changes([simulator("S1", "iPhone 16")], simctl).plan("S1", to: .template))

        let line = try plan.run()

        #expect(plan.scope == "ios:18.6")
        #expect(simctl.runs == [["erase", "S1"], ["rename", "S1", "SimMER Template - iPhone 16 - iOS 18.6"],
                                ["boot", "S1"], ["bootstatus", "S1"], ["shutdown", "S1"]])
        #expect(line == #"kind sim S1 template "iPhone 16" -> "SimMER Template - iPhone 16 - iOS 18.6""#)
    }

    @Test func `should make a template fixed again by its first name`() throws {
        let simctl = Simctl()
        let plan = try plan(changes([simulator("T1", "SimMER Template - iPhone 16 - iOS 18.6")], simctl).plan("T1", to: .fixed))

        _ = try plan.run()

        #expect(simctl.runs == [["rename", "T1", "iPhone 16"]])
    }

    @Test func `should refuse a booted simulator`() {
        let outcome = changes([simulator("S1", "iPhone 16", state: .booted)], Simctl()).plan("S1", to: .template)

        guard case .refused(.booted, _) = outcome else { Issue.record("\(outcome)"); return }
    }

    @Test func `should refuse to make a template fixed while instances of it live`() {
        let sims = [simulator("T1", "SimMER Template - iPhone 16 - iOS 18.6"),
                    simulator("I1", "SimMER Instance - iPhone 16 - iOS 18.6", state: .booted)]

        let outcome = changes(sims, Simctl()).plan("T1", to: .fixed)

        guard case .refused(.liveCopies, _) = outcome else { Issue.record("\(outcome)"); return }
    }

    @Test func `should refuse an instance, and a template name taken`() {
        let sims = [simulator("I1", "SimMER Instance - iPhone 16 - iOS 18.6"), simulator("S1", "iPhone 16"),
                    simulator("T1", "SimMER Template - iPhone 16 - iOS 18.6")]
        let c = changes(sims, Simctl())

        guard case .refused(.isInstance, _) = c.plan("I1", to: .template) else { Issue.record("instance"); return }
        guard case .refused(.nameTaken, _) = c.plan("S1", to: .template) else { Issue.record("taken"); return }
    }

    @Test func `should answer already, and unknown for another family's device`() {
        let c = changes([simulator("S1", "iPhone 16")], Simctl())

        guard case .already = c.plan("S1", to: .fixed) else { Issue.record("already"); return }
        guard case .unknown = c.plan("Pixel_9", to: .fixed) else { Issue.record("unknown"); return }
    }
}

/// An AVD made a template or fixed — its folder real, the emulator stood in for.
@Suite("AndroidKindChanges")
struct AndroidKindChangesTests {
    private func avd(snapshot: Bool) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kind-\(UUID()).avd")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("snapshots"), withIntermediateDirectories: true)
        try Data("image.sysdir.1 = system-images/android-36/google_apis/arm64-v8a/\n".utf8)
            .write(to: folder.appendingPathComponent("config.ini"))
        if snapshot {
            let clean = folder.appendingPathComponent("snapshots/simmer_clean")
            try FileManager.default.createDirectory(at: clean, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: clean.appendingPathComponent("ram.bin"))
            try Data("s".utf8).write(to: folder.appendingPathComponent("simmer_clean.stamp"))
            try AndroidKindChanges.readOnly(clean)
        }
        return folder
    }

    private func changes(_ folder: URL, running: [RunningEmulator] = [], short: String? = nil) -> AndroidKindChanges {
        var c = AndroidKindChanges(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                   adb: AndroidTool(executable: URL(fileURLWithPath: "/sdk/platform-tools/adb")))
        c.folder = { _ in folder }
        c.running = { running }
        c.shortfall = { _ in short }
        c.launch = { _, _ in }
        return c
    }

    @Test func `should make a template fixed by removing its locked snapshot and stamp`() throws {
        let folder = try avd(snapshot: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        guard case .plan(let plan) = changes(folder).plan("Simmer_API36_Pixel9", to: .fixed) else { Issue.record("no plan"); return }

        let line = try plan.run()

        #expect(plan.scope == "android:36")
        #expect(line == "kind avd Simmer_API36_Pixel9 fixed")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("snapshots/simmer_clean").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("simmer_clean.stamp").path))
    }

    @Test func `should refuse a running AVD, and one whose copies run`() throws {
        let folder = try avd(snapshot: true)
        defer { try? AndroidKindChanges.writable(folder); try? FileManager.default.removeItem(at: folder) }
        let own = [RunningEmulator(serial: "emulator-5554", avd: "A", control: nil)]
        let copy = [RunningEmulator(serial: "emulator-5600", avd: "A", control: nil)]

        guard case .refused(.booted, _) = changes(folder, running: own).plan("A", to: .template) else { Issue.record("booted"); return }
        guard case .refused(.liveCopies, _) = changes(folder, running: copy).plan("A", to: .fixed) else { Issue.record("copies"); return }
    }

    @Test func `should refuse a snapshot without the disk for it`() throws {
        let folder = try avd(snapshot: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        guard case .refused(.lowDisk, _) = changes(folder, short: "10 GB free").plan("A", to: .template) else { Issue.record("disk"); return }
    }

    @Test func `should answer already for a fixed AVD made fixed, and unknown without one`() throws {
        let folder = try avd(snapshot: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        guard case .already = changes(folder).plan("A", to: .fixed) else { Issue.record("already"); return }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("none-\(UUID()).avd")
        guard case .unknown = changes(missing).plan("A", to: .fixed) else { Issue.record("unknown"); return }
    }
}

/// Kind changes run as jobs, one at a time, each logged as setup logs.
@Suite("KindJobs")
struct KindJobsTests {
    private final class Deferred: @unchecked Sendable {
        private let lock = NSLock()
        private var work: [@Sendable () -> Void] = []
        func add(_ w: @escaping @Sendable () -> Void) { lock.withLock { work.append(w) } }
        func runAll() { let all = lock.withLock { work }; all.forEach { $0() } }
    }

    private func log() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("kind-\(UUID())/changes.log")
    }

    @Test func `should run a change as a job and append it to the change log`() throws {
        let changes = MockKindChanges()
        given(changes).plan(.any, to: .any).willReturn(.plan(KindChangePlan(scope: "ios:18.6") { "kind sim S1 template" }))
        let deferred = Deferred()
        let file = log()
        let jobs = KindJobs(changes: changes, log: file, run: { deferred.add($0) })

        guard case .started(let id) = jobs.start("S1", to: .template) else { Issue.record("not started"); return }
        #expect(jobs.job(id)?.state == .running)
        deferred.runAll()

        #expect(jobs.job(id)?.state == .done)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasSuffix(" kind sim S1 template src=baguette scope=ios:18.6\n"))
    }

    @Test func `should refuse a second change while one runs`() {
        let changes = MockKindChanges()
        given(changes).plan(.any, to: .any).willReturn(.plan(KindChangePlan(scope: "android:36") { "x" }))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })

        _ = jobs.start("A", to: .template)

        #expect(jobs.start("B", to: .template) == .refused(.busy, "another kind change is running on this Mac"))
    }

    @Test func `should report a failed change with what it said, and log nothing`() {
        struct Broke: Error, CustomStringConvertible { var description: String { "A did not boot" } }
        let changes = MockKindChanges()
        given(changes).plan(.any, to: .any).willReturn(.plan(KindChangePlan(scope: "android:36") { throw Broke() }))
        let file = log()
        let jobs = KindJobs(changes: changes, log: file, run: { $0() })

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not started"); return }

        #expect(jobs.job(id)?.state == .failed)
        #expect(jobs.job(id)?.error == "A did not boot")
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func `should run a variant change as a job beside kind changes, one at a time`() throws {
        let kinds = MockKindChanges()
        given(kinds).plan(.any, to: .any).willReturn(.plan(KindChangePlan(scope: "android:35") { "x" }))
        let variants = MockVariantChanges()
        given(variants).plan(.any, .any).willReturn(.plan(KindChangePlan(scope: "android:35") { "variant avd A_slim made from A" }))
        let deferred = Deferred(), file = log()
        let jobs = KindJobs(changes: kinds, variants: variants, log: file, run: { deferred.add($0) })

        guard case .started(let id) = jobs.start("A", variant: .make(.slim)) else { Issue.record("not started"); return }
        #expect(jobs.start("B", to: .fixed) == .refused(.busy, "another kind change is running on this Mac"))
        deferred.runAll()

        #expect(jobs.job(id)?.listing["to"] as? String == "make slim")
        #expect(jobs.job(id)?.state == .done)
        #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix(" variant avd A_slim made from A src=baguette scope=android:35\n"))
    }

    @Test func `should answer refusals with their code and 409`() {
        let response = Server.kindResponse(.refused(.booted, "on"))

        #expect(response.status == .conflict)
        #expect(Server.kindResponse(.already).status == .ok)
        #expect(Server.kindResponse(.unknown).status == .notFound)
        #expect(Server.kindResponse(.started("j")).status == .accepted)
    }
}
