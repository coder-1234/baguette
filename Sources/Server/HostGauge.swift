import Foundation
import Mockable

/// Reads this Mac's memory, disk and CPU counters. `@Mockable` so the
/// route is tested without depending on the machine running the suite;
/// the real reading is `MachHostGauge`, in `Internal/System/`.
@Mockable
protocol HostGauge: Sendable {
    func counters() throws -> HostCounters
}

enum HostGaugeError: Error, Equatable, CustomStringConvertible {
    case unreadable(String)

    var description: String {
        switch self {
        case .unreadable(let what): "host counters unreadable: \(what)"
        }
    }
}
