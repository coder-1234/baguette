import Foundation

/// A running emulator, as the discovery file it writes while it runs
/// describes it (`~/Library/Caches/TemporaryItems/avd/running/pid_<pid>.ini`):
/// its adb serial (`emulator-` + `port.serial`), its AVD, and where its control
/// API answers — the gRPC port and token. An emulator started without gRPC
/// is still that AVD, running; it just has no control API.
struct RunningEmulator: Equatable, Sendable {
    /// Where an emulator's control API answers.
    struct ControlAPI: Equatable, Sendable {
        let port: Int
        let token: String
    }

    let serial: String
    let avd: String
    let control: ControlAPI?

    init(serial: String, avd: String, control: ControlAPI?) {
        self.serial = serial
        self.avd = avd
        self.control = control
    }

    init(serial: String, avd: String, port: Int, token: String) {
        self.init(serial: serial, avd: avd, control: ControlAPI(port: port, token: token))
    }

    init?(ini: String) {
        let values = Dictionary(ini.split(whereSeparator: \.isNewline).compactMap { line -> (String, String)? in
            guard let equals = line.firstIndex(of: "=") else { return nil }
            return (String(line[..<equals]), String(line[line.index(after: equals)...]))
        }, uniquingKeysWith: { first, _ in first })
        guard let console = values["port.serial"], let avd = values["avd.name"], !avd.isEmpty else { return nil }
        let control = values["grpc.port"].flatMap(Int.init).flatMap { port in
            values["grpc.token"].map { ControlAPI(port: port, token: $0) }
        }
        self.init(serial: "emulator-\(console)", avd: avd, control: control)
    }

    /// Where running emulators write their discovery files.
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/TemporaryItems/avd/running")

    /// Every emulator running now, from the discovery files in `folder`.
    /// An emulator killed outright leaves its `pid_<pid>.ini` behind until
    /// the next one starts, so a file whose process is gone isn't one.
    static func all(in folder: URL = folder,
                    alive: (Int32) -> Bool = isAlive) -> [RunningEmulator] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "ini" }
            .filter { file in pid(of: file).map(alive) ?? true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { (try? String(contentsOf: $0, encoding: .utf8)).flatMap(RunningEmulator.init(ini:)) }
    }

    private static func pid(of file: URL) -> Int32? {
        let name = file.deletingPathExtension().lastPathComponent
        guard name.hasPrefix("pid_") else { return nil }
        return Int32(name.dropFirst(4))
    }

    /// Whether a process with this id runs (one of another user's counts).
    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
