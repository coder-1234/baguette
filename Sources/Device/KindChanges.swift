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
    /// The device already has the opposite change queued or running.
    case changing = "CHANGING"
    /// A slim AVD: never fixed, made and removed only as a variant.
    case isSlim = "IS_SLIM"
    /// A fixed device: always full, never slimmed.
    case isFixed = "IS_FIXED"
    /// The type's only AVD on this Mac.
    case lastVariant = "LAST_VARIANT"
    /// Not on this Mac's slim list, or no slimming tool here.
    case notSlimmable = "NOT_SLIMMABLE"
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

/// Making or removing one variant of a template type on this Mac:
/// `{"make": "slim"}` or `{"remove": "slim"|"full"}`.
public enum VariantAction: Equatable, Sendable {
    case make(Variant)
    case remove(Variant)

    /// Only slim is made; a full AVD is setup's.
    public static func parse(_ body: Data) -> VariantAction? {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        if let made = (json["make"] as? String).flatMap(Variant.init(rawValue:)), made == .slim { return .make(made) }
        if let removed = (json["remove"] as? String).flatMap(Variant.init(rawValue:)) { return .remove(removed) }
        return nil
    }

    /// The action a job's `label` names, back from the queue on disk.
    public init?(label: String) {
        let words = label.split(separator: " ").map(String.init)
        guard words.count == 2, let variant = Variant(rawValue: words[1]) else { return nil }
        switch words[0] {
        case "make" where variant == .slim: self = .make(variant)
        case "remove": self = .remove(variant)
        default: return nil
        }
    }

    /// `make slim`, `remove full`: what a job's listing says it does.
    public var label: String {
        switch self {
        case .make(let v): "make \(v.rawValue)"
        case .remove(let v): "remove \(v.rawValue)"
        }
    }
}

/// One family's variant changes.
@Mockable
public protocol VariantChanges: Sendable {
    /// Checks whether `action` can be done to `id` now; does nothing yet.
    func plan(_ id: String, _ action: VariantAction) -> KindPlanOutcome
    /// Every device of `id`'s type here, full and slim: a change of one keeps them all.
    func variants(of id: String) -> [String]
}

/// Every family's; the first that knows the device answers.
public struct CombinedVariantChanges: VariantChanges {
    private let sources: [any VariantChanges]

    public init(_ sources: [any VariantChanges]) { self.sources = sources }

    public func plan(_ id: String, _ action: VariantAction) -> KindPlanOutcome {
        for source in sources {
            let outcome = source.plan(id, action)
            if case .unknown = outcome { continue }
            return outcome
        }
        return .unknown
    }

    public func variants(of id: String) -> [String] {
        sources.lazy.map { $0.variants(of: id) }.first { $0 != [id] } ?? [id]
    }
}
