import Darwin
import Foundation

/// The irreducible macOS calls behind `HostGauge`: Mach VM statistics,
/// the memory-pressure sysctl, volume capacity and load average. Nothing
/// here decides anything; `HostResources.from` does.
struct MachHostGauge: HostGauge {

    func counters() throws -> HostCounters {
        let vm = try vmStatistics()
        var load = [Double](repeating: 0, count: 3)
        let loaded = getloadavg(&load, 3)
        return HostCounters(
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            pageSizeBytes: UInt64(getpagesize()),
            internalPages: UInt64(vm.internal_page_count),
            purgeablePages: UInt64(vm.purgeable_count),
            wiredPages: UInt64(vm.wire_count),
            compressedPages: UInt64(vm.compressor_page_count),
            pressureLevel: pressureLevel(),
            swapUsedBytes: swapUsedBytes(),
            volumes: Self.deviceHomes().compactMap(volume),
            cores: ProcessInfo.processInfo.activeProcessorCount,
            load1m: loaded > 0 ? load[0] : 0
        )
    }

    private func vmStatistics() throws -> vm_statistics64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            throw HostGaugeError.unreadable("host_statistics64 returned \(result)")
        }
        return stats
    }

    private func pressureLevel() -> Int32 {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return 0 }
        return level
    }

    private func swapUsedBytes() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }

    /// Where simulators and emulators keep their disks.
    private static func deviceHomes() -> [(role: String, path: String)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let env = ProcessInfo.processInfo.environment
        let avd = env["ANDROID_AVD_HOME"] ?? "\(home)/.android/avd"
        return [
            ("simulators", "\(home)/Library/Developer/CoreSimulator/Devices"),
            ("emulators", avd),
        ]
    }

    /// Capacity of the volume holding `path`, measured at its nearest
    /// existing ancestor so a Mac without Android tools still answers.
    private func volume(_ home: (role: String, path: String)) -> HostCounters.Volume? {
        var url = URL(fileURLWithPath: home.path)
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
            url.deleteLastPathComponent()
        }
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeUUIDStringKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return HostCounters.Volume(
            role: home.role, path: home.path, volumeId: values.volumeUUIDString,
            totalBytes: UInt64(max(total, 0)), freeBytes: UInt64(max(free, 0))
        )
    }
}
