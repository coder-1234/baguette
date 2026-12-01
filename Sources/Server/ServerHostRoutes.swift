import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket

/// The host-resources route, kept out of `Server.swift`'s main body like
/// the other route groups.
extension Server {

    /// `GET /host/resources.json`
    ///
    /// Read-only: how much memory, disk and CPU this Mac has left, so a
    /// pool in front of several Macs can choose where to boot the next
    /// device. Behind the same browser-trust check as `/simulators.json`.
    func registerHostRoutes(
        on router: some RouterMethods<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?,
        gauge: any HostGauge = MachHostGauge()
    ) {
        router.get("/host/resources.json") { r, _ in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            return Self.hostResources(gauge: gauge)
        }
    }

    /// Split out from the route closure so unit tests drive both branches
    /// without Hummingbird.
    static func hostResources(gauge: any HostGauge) -> Response {
        do {
            return jsonResponse(HostResources.from(try gauge.counters()).json)
        } catch {
            return pluginError("\(error)", status: .serviceUnavailable)
        }
    }
}
