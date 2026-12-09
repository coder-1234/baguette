import Testing
import Foundation
import Mockable
import HTTPTypes
@testable import Baguette

/// Handler-level coverage for `GET /host/resources.json`, driven through
/// the pure `Server.hostResources` helper with a `MockHostGauge`.
@Suite("Server host resources route")
struct HostResourcesRouteTests {

    private let sample = HostCounters(
        physicalMemoryBytes: 8 << 30, pageSizeBytes: 16_384,
        internalPages: 1, purgeablePages: 0, wiredPages: 0, compressedPages: 0,
        pressureLevel: 1, swapUsedBytes: 0, volumes: [], cores: 8, load1m: 0.5
    )

    @Test func `should answer with the host's resources`() {
        let gauge = MockHostGauge()
        given(gauge).counters().willReturn(sample)

        let response = Server.hostResources(gauge: gauge)

        #expect(response.status == .ok)
        #expect(response.headers[.contentType] == "application/json")
    }

    @Test func `should answer unavailable when the host can't be read`() {
        let gauge = MockHostGauge()
        given(gauge).counters().willThrow(HostGaugeError.unreadable("host_statistics64 failed"))

        let response = Server.hostResources(gauge: gauge)

        #expect(response.status == .serviceUnavailable)
    }
}
