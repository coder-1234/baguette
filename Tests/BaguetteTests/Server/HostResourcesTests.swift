import Testing
import Foundation
@testable import Baguette

/// How much room the Mac has left for more devices, as a pool in front
/// of several Macs needs it: memory macOS can hand out, its pressure
/// level, free disk where devices live, and CPU load.
@Suite("Host resources")
struct HostResourcesTests {

    private let gb: UInt64 = 1 << 30
    private let pagesPerGB: UInt64 = 65_536   // 16 KB pages

    private func counters(
        appPages: UInt64? = nil,
        internalPages: UInt64? = nil,
        purgeablePages: UInt64? = nil,
        wiredPages: UInt64? = nil,
        compressedPages: UInt64? = nil,
        pressureLevel: Int32 = 1,
        swapUsedBytes: UInt64 = 0,
        volumes: [HostCounters.Volume] = []
    ) -> HostCounters {
        HostCounters(
            physicalMemoryBytes: 32 * gb,
            pageSizeBytes: 16_384,
            internalPages: internalPages ?? 20 * pagesPerGB,
            purgeablePages: purgeablePages ?? 2 * pagesPerGB,
            wiredPages: wiredPages ?? 4 * pagesPerGB,
            compressedPages: compressedPages ?? 2 * pagesPerGB,
            pressureLevel: pressureLevel,
            swapUsedBytes: swapUsedBytes,
            volumes: volumes,
            cores: 10,
            load1m: 3.25
        )
    }

    @Test func `should count memory as available unless apps, the kernel or the compressor hold it`() {
        // used = (20 − 2) app + 4 wired + 2 compressed = 24 GB of 32
        let resources = HostResources.from(counters())

        #expect(resources.memory.totalBytes == 32 * gb)
        #expect(resources.memory.availableBytes == 8 * gb)
    }

    @Test func `should count purgeable memory only once when apps hold it`() {
        // Purgeable pages live inside internal ones: counting them again
        // would report memory that isn't there.
        let resources = HostResources.from(counters(internalPages: 10 * pagesPerGB, purgeablePages: 10 * pagesPerGB))

        #expect(resources.memory.availableBytes == 26 * gb)
    }

    @Test func `should report no app memory when purgeable reads above internal mid-update`() {
        let resources = HostResources.from(counters(internalPages: 1 * pagesPerGB, purgeablePages: 3 * pagesPerGB))

        #expect(resources.memory.availableBytes == 26 * gb)
    }

    @Test func `should report no available memory when the counters read above the Mac's total`() {
        let resources = HostResources.from(counters(internalPages: 40 * pagesPerGB, purgeablePages: 0))

        #expect(resources.memory.availableBytes == 0)
    }

    @Test func `should report less available memory when the host is swapping`() {
        // Swapped-out pages leave the used counters, so a full Mac would
        // otherwise read as having room: 8 GB free less 3 GB in swap.
        let resources = HostResources.from(counters(swapUsedBytes: 3 * gb))

        #expect(resources.memory.availableBytes == 5 * gb)
        #expect(resources.memory.swapUsedBytes == 3 * gb)
    }

    @Test func `should report no available memory when swap exceeds what is free`() {
        let resources = HostResources.from(counters(swapUsedBytes: 12 * gb))

        #expect(resources.memory.availableBytes == 0)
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
                  volumeId: "A", totalBytes: 1000 * gb, freeBytes: 120 * gb),
            .init(role: "emulators", path: "/Users/ci/.android/avd",
                  volumeId: "B", totalBytes: 2000 * gb, freeBytes: 900 * gb),
        ]))

        #expect(resources.disks.map(\.role) == ["simulators", "emulators"])
        #expect(resources.disks.map(\.freeBytes) == [120 * gb, 900 * gb])
    }

    @Test func `should describe the host as JSON a pool can read`() throws {
        let json = HostResources.from(counters(swapUsedBytes: 1 * gb, volumes: [
            .init(role: "simulators", path: "/sims", volumeId: "VOL-1", totalBytes: 10 * gb, freeBytes: 3 * gb),
        ])).json

        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let memory = try #require(object["memory"] as? [String: Any])
        let disks = try #require(object["disks"] as? [[String: Any]])
        let cpu = try #require(object["cpu"] as? [String: Any])
        #expect(memory["totalBytes"] as? UInt64 == 32 * gb)
        #expect(memory["availableBytes"] as? UInt64 == 7 * gb)
        #expect(memory["swapUsedBytes"] as? UInt64 == 1 * gb)
        #expect(memory["pressure"] as? String == "normal")
        #expect(disks.first?["role"] as? String == "simulators")
        #expect(disks.first?["volumeId"] as? String == "VOL-1")
        #expect(disks.first?["freeBytes"] as? UInt64 == 3 * gb)
        #expect(cpu["cores"] as? Int == 10)
        #expect(cpu["load1m"] as? Double == 3.25)
    }

    @Test func `should name the volume after its role when macOS gives it no identity`() throws {
        let json = HostResources.from(counters(volumes: [
            .init(role: "emulators", path: "/avd", volumeId: nil, totalBytes: 10 * gb, freeBytes: 3 * gb),
        ])).json

        let object = try #require(
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        )
        let disks = try #require(object["disks"] as? [[String: Any]])
        #expect(disks.first?["volumeId"] as? String == "unknown-volume:emulators")
    }
}
