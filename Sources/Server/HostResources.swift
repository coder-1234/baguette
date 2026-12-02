import Foundation

/// The raw numbers macOS gives about this Mac, before anything is decided
/// from them. Read by a `HostGauge`; turned into `HostResources`.
struct HostCounters: Equatable, Sendable {

    /// Free space on the volume that holds one kind of device.
    struct Volume: Equatable, Sendable {
        let role: String
        let path: String
        let totalBytes: UInt64
        let freeBytes: UInt64
    }

    let physicalMemoryBytes: UInt64
    let pageSizeBytes: UInt64
    let freePages: UInt64
    let inactivePages: UInt64
    let speculativePages: UInt64
    let purgeablePages: UInt64
    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warn, 4 critical.
    let pressureLevel: Int32
    let volumes: [Volume]
    let cores: Int
    let load1m: Double
}

/// How much room this Mac has left for more devices: what a pool in front
/// of several Macs weighs before booting one more simulator or emulator.
struct HostResources: Equatable, Sendable {

    enum Pressure: String, Sendable { case normal, warn, critical, unknown }

    struct Memory: Equatable, Sendable {
        let totalBytes: UInt64
        /// What macOS can hand out without swapping: free pages plus the
        /// cache it drops on demand. `free` alone is always near zero.
        let availableBytes: UInt64
        let pressure: Pressure
    }

    struct CPU: Equatable, Sendable {
        let cores: Int
        let load1m: Double
    }

    let memory: Memory
    let disks: [HostCounters.Volume]
    let cpu: CPU

    static func from(_ counters: HostCounters) -> HostResources {
        let reclaimablePages = counters.freePages + counters.inactivePages
            + counters.speculativePages + counters.purgeablePages
        return HostResources(
            memory: Memory(
                totalBytes: counters.physicalMemoryBytes,
                availableBytes: reclaimablePages * counters.pageSizeBytes,
                pressure: pressure(level: counters.pressureLevel)
            ),
            disks: counters.volumes,
            cpu: CPU(cores: counters.cores, load1m: counters.load1m)
        )
    }

    private static func pressure(level: Int32) -> Pressure {
        switch level {
        case 1: .normal
        case 2: .warn
        case 4: .critical
        default: .unknown
        }
    }

    var json: String {
        let object: [String: Any] = [
            "memory": [
                "totalBytes": memory.totalBytes,
                "availableBytes": memory.availableBytes,
                "pressure": memory.pressure.rawValue,
            ],
            "disks": disks.map { volume -> [String: Any] in
                [
                    "role": volume.role,
                    "path": volume.path,
                    "totalBytes": volume.totalBytes,
                    "freeBytes": volume.freeBytes,
                ]
            },
            "cpu": ["cores": cpu.cores, "load1m": cpu.load1m],
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
