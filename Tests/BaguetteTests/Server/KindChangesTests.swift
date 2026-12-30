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
        func runAll() { let all = lock.withLock { defer { work = [] }; return work }; all.forEach { $0() } }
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

    /// A device's plan as the test says it is now.
    private final class Changes: KindChanges, @unchecked Sendable {
        private let lock = NSLock()
        private var _outcome: [String: KindPlanOutcome] = [:]
        func set(_ id: String, _ outcome: KindPlanOutcome) { lock.withLock { _outcome[id] = outcome } }
        func plan(_ id: String, to target: DeviceKindTarget) -> KindPlanOutcome {
            lock.withLock { _outcome[id] ?? .unknown }
        }
    }

    private func plan(_ line: String) -> KindPlanOutcome { .plan(KindChangePlan(scope: "ios:18.6") { line }) }

    @Test func `should queue a second change while one runs, and start it when the first ends`() {
        let changes = Changes(), deferred = Deferred()
        changes.set("A", plan("a")); changes.set("B", plan("b"))
        let jobs = KindJobs(changes: changes, log: log(), run: { deferred.add($0) })

        guard case .started(let a) = jobs.start("A", to: .template),
              case .started(let b) = jobs.start("B", to: .template) else { Issue.record("not queued"); return }
        #expect(jobs.job(a)?.state == .running)
        #expect(jobs.job(b)?.state == .pending)
        #expect(jobs.job(b)?.waiting == "mac_busy")
        deferred.runAll()

        #expect(jobs.job(a)?.state == .done)
        #expect(jobs.job(b)?.state == .running)
    }

    @Test func `should wait while the device is leased, then convert once it is off`() {
        let changes = Changes()
        changes.set("S1", .refused(.booted, "S1 is Booted"))
        let jobs = KindJobs(changes: changes, log: log(), run: { $0() })

        guard case .started(let id) = jobs.start("S1", to: .template) else { Issue.record("not queued"); return }
        #expect(jobs.job(id)?.state == .pending)
        #expect(jobs.job(id)?.waiting == "booted")

        changes.set("S1", plan("kind sim S1 template"))
        jobs.pump()

        #expect(jobs.job(id)?.state == .done)
    }

    @Test func `should answer the same job for the same change and refuse the opposite one`() {
        let changes = Changes()
        changes.set("S1", .refused(.booted, "on"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })

        let first = jobs.start("S1", to: .template)

        #expect(jobs.start("S1", to: .template) == first)
        guard case .refused(.changing, _) = jobs.start("S1", to: .fixed) else { Issue.record("opposite not refused"); return }
    }

    @Test func `should refuse the opposite change while one runs, and cancel only a pending one`() {
        let changes = Changes()
        changes.set("A", plan("a")); changes.set("B", .refused(.booted, "on"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })

        guard case .started(let a) = jobs.start("A", to: .template),
              case .started(let b) = jobs.start("B", to: .fixed) else { Issue.record("not queued"); return }

        guard case .refused(.changing, _) = jobs.start("A", to: .fixed) else { Issue.record("not refused"); return }
        #expect(jobs.cancel(a) == .running)
        #expect(jobs.cancel(b) == .cancelled)
        #expect(jobs.job(b)?.state == .cancelled)
        #expect(jobs.marks()["B"] == nil)
    }

    @Test func `should keep its queue across a restart and mark a change cut off as interrupted`() {
        let changes = Changes(), file = log()
        changes.set("A", plan("a")); changes.set("B", .refused(.booted, "on"))
        let before = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in false })
        guard case .started(let a) = before.start("A", to: .template),
              case .started(let b) = before.start("B", to: .fixed) else { Issue.record("not queued"); return }

        let after = KindJobs(changes: changes, log: file, run: { _ in }, pid: 2, alive: { _ in false })

        #expect(after.job(a)?.state == .interrupted)
        #expect(after.job(b)?.state == .pending)
        #expect(after.marks()["A"]?["state"] as? String == "interrupted")
        guard case .started(let again) = after.start("A", to: .template), again != a else { Issue.record("not asked again"); return }
        #expect(after.job(a) == nil)
    }

    @Test func `should wait while setup holds the lock, and take it once setup has gone`() throws {
        let changes = Changes(), file = log()
        changes.set("A", plan("a"))
        let setupAlive = Locked(true)
        let jobs = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in setupAlive.value },
                            started: { _ in nil })
        try FileManager.default.createDirectory(at: jobs.lockDir, withIntermediateDirectories: true)
        try Data("4242\n".utf8).write(to: jobs.lockDir.appendingPathComponent("pid"))

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }
        #expect(jobs.job(id)?.waiting == "setup")

        setupAlive.value = false
        jobs.pump()

        #expect(jobs.job(id)?.state == .running)
        #expect(try String(contentsOf: jobs.lockDir.appendingPathComponent("pid"), encoding: .utf8) == "1\n")
    }

    @Test func `should mark listed devices with their change`() {
        let changes = Changes()
        changes.set("S1", .refused(.booted, "on"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })
        _ = jobs.start("S1", to: .template)

        let json = jobs.annotate(#"{"available":[{"udid":"S2"}],"running":[{"udid":"S1"}]}"#, list: "available", "running")

        #expect(json.contains(#""kindChange":{"#))
        #expect(json.contains(#""state":"pending""#))
        #expect(json.components(separatedBy: "kindChange").count == 2)
        #expect(jobs.annotate(#"{"available":[{"udid":"S1"}]}"#, list: "available", "running").contains("kindChange"))
    }

    @Test func `should refuse an erase or boot of a device being changed now`() async {
        let changes = Changes()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })
        _ = jobs.start("A", to: .template)

        #expect(await jobs.using("A") { 1 } == nil)
        #expect(await jobs.using("B") { 1 } == 1)
    }

    private final class Locked<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var _value: T
        init(_ value: T) { _value = value }
        var value: T { get { lock.withLock { _value } } set { lock.withLock { _value = newValue } } }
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

    /// A type's variant plans as the test says they are now; `A` and `A_slim` are one type.
    private final class Variants: VariantChanges, @unchecked Sendable {
        private let lock = NSLock()
        private var _outcome: [String: KindPlanOutcome] = [:]
        func set(_ id: String, _ outcome: KindPlanOutcome) { lock.withLock { _outcome[id] = outcome } }
        func plan(_ id: String, _ action: VariantAction) -> KindPlanOutcome {
            lock.withLock { _outcome["\(id) \(action.label)"] ?? .unknown }
        }
        func variants(of id: String) -> [String] {
            let base = id.hasSuffix("_slim") ? String(id.dropLast(5)) : id
            return [base, base + "_slim"]
        }
    }

    @Test func `should queue a variant change while another change runs, and start it when that one ends`() throws {
        let changes = Changes(), variants = Variants(), deferred = Deferred(), file = log()
        changes.set("A", plan("a"))
        variants.set("B make slim", .plan(KindChangePlan(scope: "android:35") { "variant avd B_slim made from B" }))
        let jobs = KindJobs(changes: changes, variants: variants, log: file, run: { deferred.add($0) })

        guard case .started(let a) = jobs.start("A", to: .template),
              case .started(let b) = jobs.start("B", variant: .make(.slim)) else { Issue.record("not queued"); return }
        #expect(jobs.job(b)?.state == .pending)
        #expect(jobs.job(b)?.waiting == "mac_busy")
        deferred.runAll()
        #expect(jobs.job(a)?.state == .done)
        #expect(jobs.job(b)?.state == .running)
        deferred.runAll()

        #expect(jobs.job(b)?.listing["to"] as? String == "make slim")
        #expect(jobs.job(b)?.state == .done)
        #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix(" variant avd B_slim made from B src=baguette scope=android:35\n"))
    }

    @Test func `should wait to remove a slim copy while it is leased, then remove it once it is free`() {
        let variants = Variants()
        variants.set("A remove slim", .refused(.liveCopies, "A_slim runs"))
        let jobs = KindJobs(changes: Changes(), variants: variants, log: log(), run: { $0() })

        guard case .started(let id) = jobs.start("A", variant: .remove(.slim)) else { Issue.record("not queued"); return }
        #expect(jobs.job(id)?.state == .pending)
        #expect(jobs.job(id)?.waiting == "live_copies")

        variants.set("A remove slim", .plan(KindChangePlan(scope: "android:35") { "variant avd A_slim removed" }))
        jobs.pump()

        #expect(jobs.job(id)?.state == .done)
    }

    @Test func `should answer the same job for the same variant change and refuse any other change of that type meanwhile`() {
        let changes = Changes(), variants = Variants()
        variants.set("A make slim", .refused(.booted, "A is on"))
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, variants: variants, log: log(), run: { _ in })

        let first = jobs.start("A", variant: .make(.slim))

        #expect(jobs.start("A", variant: .make(.slim)) == first)
        guard case .refused(.changing, _) = jobs.start("A", variant: .remove(.full)) else { Issue.record("other variant"); return }
        guard case .refused(.changing, _) = jobs.start("A", to: .fixed) else { Issue.record("kind"); return }
        guard case .refused(.changing, _) = jobs.start("A_slim", variant: .remove(.slim)) else { Issue.record("slim copy"); return }
    }

    @Test func `should refuse a variant change at once when it can never be done`() {
        let variants = Variants()
        variants.set("A make slim", .refused(.isFixed, "A is a fixed device"))
        let jobs = KindJobs(changes: Changes(), variants: variants, log: log(), run: { _ in })

        #expect(jobs.start("A", variant: .make(.slim)) == .refused(.isFixed, "A is a fixed device"))
        #expect(jobs.start("Z", variant: .make(.slim)) == .unknown)
    }

    @Test func `should keep a queued variant change across a restart and run it once its type is free`() {
        let variants = Variants(), file = log()
        variants.set("A remove full", .refused(.booted, "on"))
        let before = KindJobs(changes: Changes(), variants: variants, log: file, run: { _ in }, pid: 1, alive: { _ in false })
        guard case .started(let id) = before.start("A", variant: .remove(.full)) else { Issue.record("not queued"); return }

        variants.set("A remove full", .plan(KindChangePlan(scope: "android:35") { "variant avd A removed" }))
        let after = KindJobs(changes: Changes(), variants: variants, log: file, run: { $0() }, pid: 2, alive: { _ in false })
        after.pump()

        #expect(after.job(id)?.state == .done)
        #expect(after.variantMarks().isEmpty)
    }

    @Test func `should mark both copies of a type with its variant change, apart from kind changes`() {
        let variants = Variants()
        variants.set("A remove slim", .refused(.booted, "on"))
        let jobs = KindJobs(changes: Changes(), variants: variants, log: log(), run: { _ in })
        _ = jobs.start("A", variant: .remove(.slim))

        let json = jobs.annotate(#"{"templates":[{"id":"A"},{"id":"A_slim"},{"id":"B"}]}"#, list: "templates")

        #expect(json.components(separatedBy: #""variantChange":{"#).count == 3)
        #expect(json.contains(#""to":"remove slim""#))
        #expect(!json.contains("kindChange"))
        #expect(jobs.marks().isEmpty)
        #expect(jobs.changing("A_slim"))
    }

    @Test func `should answer refusals with their code and 409`() {
        let response = Server.kindResponse(.refused(.booted, "on"))

        #expect(response.status == .conflict)
        #expect(Server.kindResponse(.already).status == .ok)
        #expect(Server.kindResponse(.unknown).status == .notFound)
        #expect(Server.kindResponse(.started("j")).status == .accepted)
    }

    @Test func `should clear an interrupted change's mark when its device is found already changed`() {
        let changes = Changes(), file = log()
        changes.set("A", plan("a"))
        let before = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in false })
        _ = before.start("A", to: .template)
        let after = KindJobs(changes: changes, log: file, run: { _ in }, pid: 2, alive: { _ in false })
        changes.set("A", .already)

        #expect(after.start("A", to: .template) == .already)
        #expect(after.marks()["A"] == nil)
    }

    @Test func `should leave a change pending while its device is in use`() async {
        let changes = Changes()
        changes.set("A", .refused(.booted, "on"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in })
        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }
        changes.set("A", plan("a"))

        await jobs.using("A") { jobs.pump() }

        #expect(jobs.job(id)?.state == .pending)
        #expect(jobs.job(id)?.waiting == "booted")
    }

    @Test func `should wait while setup has just taken the lock without its pid yet, and take a lock left stale without one`() throws {
        let changes = Changes(), file = log()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in false })
        try FileManager.default.createDirectory(at: jobs.lockDir, withIntermediateDirectories: true)

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }
        #expect(jobs.job(id)?.waiting == "setup")

        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: jobs.lockDir.path)
        jobs.pump()

        #expect(jobs.job(id)?.state == .running)
    }

    @Test func `should keep a state file it can't read aside rather than lose it`() throws {
        let file = log()
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("kind-changes.json"))

        _ = KindJobs(changes: Changes(), log: file, run: { _ in })

        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("kind-changes.json.corrupt-") }
        #expect(kept.count == 1)
        #expect(kept.first.flatMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) } == "not json")
    }

    @Test func `should refuse to cancel a change that has ended, with 409 ENDED`() {
        let changes = Changes()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: log(), run: { $0() })
        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not started"); return }

        #expect(jobs.cancel(id) == .ended)
        #expect(Server.cancelResponse(.ended).status == .conflict)
        #expect(Server.cancelResponse(.cancelled).status == .ok)
    }

    @Test func `should take the lock when its pid now names a process started after setup took it`() throws {
        let changes = Changes(), file = log()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in true },
                            started: { _ in Date().addingTimeInterval(3600) })
        try FileManager.default.createDirectory(at: jobs.lockDir, withIntermediateDirectories: true)
        try Data("4242\n".utf8).write(to: jobs.lockDir.appendingPathComponent("pid"))

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }

        #expect(jobs.job(id)?.state == .running)
    }

    @Test func `should wait for the lock when its pid names the process that took it`() throws {
        let changes = Changes(), file = log()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: file, run: { _ in }, pid: 1, alive: { _ in true },
                            started: { _ in Date().addingTimeInterval(-3600) })
        try FileManager.default.createDirectory(at: jobs.lockDir, withIntermediateDirectories: true)
        try Data("4242\n".utf8).write(to: jobs.lockDir.appendingPathComponent("pid"))

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }

        #expect(jobs.job(id)?.waiting == "setup")
    }

    @Test func `should hold a type's slim AVD too when its full AVD is being made fixed`() {
        let changes = Changes(), variants = Variants()
        changes.set("A", .refused(.booted, "on"))
        variants.set("A_slim remove slim", plan("r"))
        let jobs = KindJobs(changes: changes, variants: variants, log: log(), run: { _ in })
        _ = jobs.start("A", to: .fixed)

        #expect(jobs.changing("A_slim"))
        guard case .refused(.changing, _) = jobs.start("A_slim", variant: .remove(.slim)) else { Issue.record("not refused"); return }
    }

    @Test func `should hold only the device itself when it is being made a template`() {
        let changes = Changes(), variants = Variants()
        changes.set("A", .refused(.booted, "on"))
        let jobs = KindJobs(changes: changes, variants: variants, log: log(), run: { _ in })
        _ = jobs.start("A", to: .template)

        #expect(!jobs.changing("A_slim"))
    }

    @Test func `should answer a change at once and start it later when the queue is checked in the background`() {
        let changes = Changes(), background = Deferred()
        changes.set("A", plan("a"))
        let jobs = KindJobs(changes: changes, log: log(), run: { _ in }, background: { background.add($0) })

        guard case .started(let id) = jobs.start("A", to: .template) else { Issue.record("not queued"); return }
        #expect(jobs.job(id)?.state == .pending)
        background.runAll()

        #expect(jobs.job(id)?.state == .running)
    }
}
