import Foundation
import Mockable

/// What a device on this Mac is made into: a template (a fresh instance per
/// lease, never leased itself) or a fixed device (leased as is, erased after).
public enum DeviceKindTarget: String, Sendable, CaseIterable {
    case template, fixed
}

/// Why a device can't change kind now: the same checks `setup.sh
/// make-template` / `make-fixed` make.
public enum KindRefusal: String, Error, Equatable, Sendable {
    /// On, so leased or in use; shut it down first.
    case booted = "BOOTED"
    /// Instances of this template still exist.
    case liveCopies = "LIVE_COPIES"
    /// Less free disk than the floor plus what the change needs.
    case lowDisk = "LOW_DISK"
    /// A lease's instance, not a device.
    case isInstance = "IS_INSTANCE"
    /// A template of that name exists already.
    case nameTaken = "NAME_TAKEN"
    /// Another change is running on this Mac.
    case busy = "BUSY"
}

/// A change checked and ready to run. `run` does the work and answers the
/// change-log line (`kind sim <id> template "a" -> "b"`); `scope` is the
/// log's scope (`ios:18.6`, `android:36`), as `setup.sh` writes it.
public struct KindChangePlan: Sendable {
    public let scope: String
    public let run: @Sendable () throws -> String

    public init(scope: String, run: @escaping @Sendable () throws -> String) {
        self.scope = scope
        self.run = run
    }
}

public enum KindPlanOutcome: Sendable {
    case plan(KindChangePlan)
    /// Already of that kind; nothing to do.
    case already
    /// Not a device this family knows.
    case unknown
    case refused(KindRefusal, String)
}

/// One family's kind changes.
@Mockable
public protocol KindChanges: Sendable {
    /// Checks whether `id` can become `target` now; does nothing yet.
    func plan(_ id: String, to target: DeviceKindTarget) -> KindPlanOutcome
}

/// Every family's; the first that knows the device answers.
public struct CombinedKindChanges: KindChanges {
    private let sources: [any KindChanges]

    public init(_ sources: [any KindChanges]) { self.sources = sources }

    public func plan(_ id: String, to target: DeviceKindTarget) -> KindPlanOutcome {
        for source in sources {
            let outcome = source.plan(id, to: target)
            if case .unknown = outcome { continue }
            return outcome
        }
        return .unknown
    }
}

/// Free disk on the boot volume against setup's floor
/// (`BAGUETTE_KIND_MIN_FREE_GB`, else 40 GB, as `VARIETY_MIN_FREE_GB`).
public enum KindChangeDisk {
    public static func floorGB(environment: [String: String] = ProcessInfo.processInfo.environment) -> Int {
        environment["BAGUETTE_KIND_MIN_FREE_GB"].flatMap(Int.init) ?? 40
    }

    public static func freeGB(path: String = "/") -> Int? {
        var stats = statfs()
        guard statfs(path, &stats) == 0 else { return nil }
        return Int(UInt64(stats.f_bavail) * UInt64(stats.f_bsize) / 1_073_741_824)
    }

    /// Nil when `need` GB above the floor is free, else why not.
    public static func shortfall(need: Int, free: Int? = freeGB(), floor: Int = floorGB()) -> String? {
        guard let free else { return nil }
        return free >= floor + need ? nil : "\(free) GB free < \(floor) GB floor + \(need) GB"
    }
}
