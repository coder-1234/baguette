import Foundation

/// The raw numbers macOS gives about this Mac, before anything is decided
/// from them. Read by a `HostGauge`; turned into `HostResources`.
struct HostCounters: Equatable, Sendable {

    /// Free space on the volume that holds one kind of device.
    struct Volume: Equatable, Sendable {
        let role: String
        let path: String
        /// Which volume this is, so two roles on one disk are seen as one.
        let volumeId: String?
        let totalBytes: UInt64
        let freeBytes: UInt64
    }

    let physicalMemoryBytes: UInt64
    let pageSizeBytes: UInt64
    let internalPages: UInt64
    let purgeablePages: UInt64
    let wiredPages: UInt64
    let compressedPages: UInt64
    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warn, 4 critical.
    let pressureLevel: Int32
    /// `vm.swapusage` used bytes: memory macOS has pushed out to disk.
    let swapUsedBytes: UInt64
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
        /// What macOS can hand out without swapping: total less app, wired
        /// and compressed memory, less what is already swapped out. Swapped
        /// pages leave the counters, so without them a full Mac reads as free.
        let availableBytes: UInt64
        let swapUsedBytes: UInt64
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
        // Counters aren't read atomically, so a difference may dip below zero.
        let appPages = counters.internalPages.subtractingClamped(counters.purgeablePages)
        let usedBytes = (appPages + counters.wiredPages + counters.compressedPages) * counters.pageSizeBytes
        return HostResources(
            memory: Memory(
                totalBytes: counters.physicalMemoryBytes,
                availableBytes: counters.physicalMemoryBytes
                    .subtractingClamped(usedBytes)
                    .subtractingClamped(counters.swapUsedBytes),
                swapUsedBytes: counters.swapUsedBytes,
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
                "swapUsedBytes": memory.swapUsedBytes,
                "pressure": memory.pressure.rawValue,
            ],
            "disks": disks.map { volume -> [String: Any] in
                [
                    "role": volume.role,
                    "path": volume.path,
                    "volumeId": volume.volumeId ?? "unknown-volume:\(volume.role)",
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

private extension UInt64 {
    func subtractingClamped(_ other: UInt64) -> UInt64 { self > other ? self - other : 0 }
}
