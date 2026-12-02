import Testing
import Foundation
@testable import Baguette

/// How much room the Mac has left for more devices, as a pool in front
/// of several Macs needs it: memory macOS can hand out, its pressure
/// level, free disk where devices live, and CPU load.
@Suite("Host resources")
struct HostResourcesTests {

    private let gb: UInt64 = 1 << 30

    private func counters(
        pressureLevel: Int32 = 1,
        volumes: [HostCounters.Volume] = []
    ) -> HostCounters {
        HostCounters(
            physicalMemoryBytes: 32 * gb,
            pageSizeBytes: 16_384,
            freePages: 65_536,          // 1 GB
            inactivePages: 131_072,     // 2 GB
            speculativePages: 32_768,   // 0.5 GB
            purgeablePages: 32_768,     // 0.5 GB
            pressureLevel: pressureLevel,
            volumes: volumes,
            cores: 10,
            load1m: 3.25
        )
    }

    @Test func `should count reclaimable cache as available memory, not only free pages`() {
        let resources = HostResources.from(counters())

        #expect(resources.memory.totalBytes == 32 * gb)
        #expect(resources.memory.availableBytes == 4 * gb)
    }

    @Test func `should report normal pressure when macOS is at ease`() {
        #expect(HostResources.from(counters(pressureLevel: 1)).memory.pressure == .normal)
    }

    @Test func `should report warn pressure when macOS starts compressing hard`() {
        #expect(HostResources.from(counters(pressureLevel: 2)).memory.pressure == .warn)
    }

    @Test func `should report critical pressure when macOS is out of memory`() {
        #expect(HostResources.from(counters(pressureLevel: 4)).memory.pressure == .critical)
    }

    @Test func `should report unknown pressure when macOS gives a level it doesn't document`() {
        #expect(HostResources.from(counters(pressureLevel: 0)).memory.pressure == .unknown)
    }

    @Test func `should report free disk for each place devices live`() {
        let resources = HostResources.from(counters(volumes: [
            .init(role: "simulators", path: "/Users/ci/Library/Developer/CoreSimulator",
                  totalBytes: 1000 * gb, freeBytes: 120 * gb),
            .init(role: "emulators", path: "/Users/ci/.android/avd",
                  totalBytes: 2000 * gb, freeBytes: 900 * gb),
        ]))

        #expect(resources.disks.map(\.role) == ["simulators", "emulators"])
        #expect(resources.disks.map(\.freeBytes) == [120 * gb, 900 * gb])
    }

    @Test func `should describe the host as JSON a pool can read`() throws {
        let json = HostResources.from(counters(volumes: [
            .init(role: "simulators", path: "/sims", totalBytes: 10 * gb, freeBytes: 3 * gb),
        ])).json

        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let memory = try #require(object["memory"] as? [String: Any])
        let disks = try #require(object["disks"] as? [[String: Any]])
        let cpu = try #require(object["cpu"] as? [String: Any])
        #expect(memory["totalBytes"] as? UInt64 == 32 * gb)
        #expect(memory["availableBytes"] as? UInt64 == 4 * gb)
        #expect(memory["pressure"] as? String == "normal")
        #expect(disks.first?["role"] as? String == "simulators")
        #expect(disks.first?["freeBytes"] as? UInt64 == 3 * gb)
        #expect(cpu["cores"] as? Int == 10)
        #expect(cpu["load1m"] as? Double == 3.25)
    }
}
