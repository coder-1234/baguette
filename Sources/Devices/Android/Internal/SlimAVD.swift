import CryptoKit
import Foundation

/// A type's slim AVD: `<name>_slim`, made from the full AVD `<name>` with
/// less memory and avdslim's switched-off apps. Its copies start with the
/// options it was saved with — `-lowram` is what lets the emulator take
/// less than 2560 MB at all; Android itself doesn't turn low-memory.
enum SlimAVD {
    static let suffix = "_slim"
    static let options = ["-memory", "1536", "-gpu", "host", "-lowram"]

    static func isSlim(_ avd: String) -> Bool { avd.hasSuffix(suffix) }
    /// The full AVD's name, for either AVD of a type.
    static func base(of avd: String) -> String { isSlim(avd) ? String(avd.dropLast(suffix.count)) : avd }
    static func slim(of base: String) -> String { base + suffix }
}

/// What an AVD's listing says of it beyond its name: its size on disk and
/// its fingerprint — the system image from `config.ini`, and the Play
/// services version and installed-apps hash setup saved when it last made
/// the AVD's snapshot (`simmer_fingerprint.json`).
struct AVDFacts: Equatable, Sendable {
    static let fingerprintFile = "simmer_fingerprint.json"

    let diskBytes: Int64
    let fingerprint: [String: String]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (at: Date, facts: AVDFacts)] = [:]

    /// Read at most once a minute per AVD: listings are polled.
    static func read(_ folder: URL, now: Date = Date()) -> AVDFacts {
        if let hit = lock.withLock({ cache[folder.path] }), now.timeIntervalSince(hit.at) < 60 { return hit.facts }
        var fingerprint: [String: String] = [:]
        if let config = try? String(contentsOf: folder.appendingPathComponent("config.ini"), encoding: .utf8),
           let sysdir = AVDImage.value(of: "image.sysdir.1", inConfig: config) {
            fingerprint["systemImage"] = sysdir.replacingOccurrences(of: "system-images/", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let data = try? Data(contentsOf: folder.appendingPathComponent(fingerprintFile)),
           let saved = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] {
            fingerprint.merge(saved) { _, new in new }
        }
        let facts = AVDFacts(diskBytes: diskBytes(folder), fingerprint: fingerprint)
        lock.withLock { cache[folder.path] = (now, facts) }
        return facts
    }

    /// Allocated bytes, so an APFS clone's shared blocks count as on disk.
    static func diskBytes(_ folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walk {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Saves what the running `serial` says: its Play services version and
    /// a hash of its package list.
    static func save(of serial: String, adb: AndroidTool, into folder: URL) {
        let shell = { (command: [String]) in
            String(decoding: (try? adb.runAndWait(["-s", serial, "shell"] + command)) ?? Data(), as: UTF8.self)
        }
        let gms = shell(["dumpsys", "package", "com.google.android.gms"]).split(whereSeparator: \.isNewline)
            .first { $0.contains("versionName=") }
            .map { String($0.split(separator: "=", maxSplits: 1)[1]).trimmingCharacters(in: .whitespaces) }
        let packages = shell(["pm", "list", "packages"]).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.sorted().joined(separator: "\n")
        let hash = SHA256.hash(data: Data(packages.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
        var saved = ["appsHash": String(hash)]
        if let gms { saved["playServices"] = gms }
        if let data = try? JSONSerialization.data(withJSONObject: saved, options: [.sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent(fingerprintFile))
        }
        lock.withLock { _ = cache.removeValue(forKey: folder.path) }
    }
}
