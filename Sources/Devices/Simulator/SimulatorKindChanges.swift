import BaguetteDevice
import Foundation

/// A simulator made a template or a fixed device again, as `setup.sh
/// make-template` / `make-fixed` do. Template: erased, renamed
/// `SimMER Template - <name> - <OS>`, booted once and shut down (a clone of a
/// booted-once simulator boots in seconds). Fixed: renamed back, once no
/// instance of it is left. The UDID stays the same either way.
struct SimulatorKindChanges: KindChanges {
    private let simulators: any Simulators
    private let simctl: SimulatorTemplates.Simctl
    private let settle: @Sendable () -> Void

    init(simulators: any Simulators,
         simctl: @escaping SimulatorTemplates.Simctl = SimulatorTemplates.xcrunSimctl,
         settle: @escaping @Sendable () -> Void = { Thread.sleep(forTimeInterval: 10) }) {
        self.simulators = simulators
        self.simctl = simctl
        self.settle = settle
    }

    func plan(_ id: String, to target: DeviceKindTarget) -> KindPlanOutcome {
        let all = simulators.all
        guard let sim = all.first(where: { $0.udid == id }) else { return .unknown }
        let name = sim.name
        if SimulatorTemplates.isInstance(named: name) { return .refused(.isInstance, "\(name) is a lease instance, not a device") }
        guard sim.state == .shutdown else { return .refused(.booted, "\(name) is \(sim.state); shut it down first") }
        let os = sim.runtime
        let scope = "ios:" + (os.hasPrefix("iOS ") ? String(os.dropFirst(4)) : os)
        let prefix = SimulatorTemplates.templatePrefix
        let simctl = self.simctl
        switch target {
        case .template:
            if name.hasPrefix(prefix) { return .already }
            let new = "\(prefix)\(name) - \(os)"
            if all.contains(where: { $0.name == new }) { return .refused(.nameTaken, "a template \"\(new)\" exists already") }
            let settle = self.settle
            return .plan(KindChangePlan(scope: scope) {
                _ = try simctl(["erase", id])
                _ = try simctl(["rename", id, new])
                _ = try simctl(["boot", id])
                _ = try? simctl(["bootstatus", id])
                settle()
                _ = try simctl(["shutdown", id])
                return "kind sim \(id) template \"\(name)\" -> \"\(new)\""
            })
        case .fixed:
            guard name.hasPrefix(prefix) else { return .already }
            let rest = String(name.dropFirst(prefix.count))
            let copies = all.filter { $0.name == SimulatorTemplates.instancePrefix + rest }.count
            if copies > 0 { return .refused(.liveCopies, "\(copies) lease instance(s) of \(name) still exist") }
            let base = rest.range(of: " - iOS ", options: .backwards).map { String(rest[..<$0.lowerBound]) } ?? rest
            return .plan(KindChangePlan(scope: scope) {
                _ = try simctl(["rename", id, base])
                return "kind sim \(id) fixed \"\(name)\" -> \"\(base)\""
            })
        }
    }
}
