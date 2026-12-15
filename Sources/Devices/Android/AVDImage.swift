import Foundation

/// An AVD's `config.ini`, read for the Android it runs: `target=android-35`
/// (or the first `image.sysdir.1` system image) named "Android 15"; a level
/// without a known name as "Android API 37"; preview codenames as nothing.
enum AVDImage {
    private static let names = [33: "Android 13", 34: "Android 14", 35: "Android 15", 36: "Android 16"]

    /// A `config.ini` key's value, with the spaces around `=` dropped.
    static func value(of key: String, inConfig text: String) -> String? {
        values(inConfig: text)[key]
    }

    private static func values(inConfig text: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            values[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
        }
        return values
    }

    static func os(inConfig text: String) -> String? {
        let values = values(inConfig: text)
        for key in ["target", "image.sysdir.1"] {
            guard let value = values[key], let range = value.range(of: "android-") else { continue }
            let level = value[range.upperBound...].prefix(while: \.isNumber)
            guard let api = Int(level) else { continue }
            return names[api] ?? "Android API \(api)"
        }
        return nil
    }

    static func os(ofAVD avd: String) -> String? {
        let config = AndroidSDKLocation.avdFolder(named: avd).appendingPathComponent("config.ini")
        return (try? String(contentsOf: config, encoding: .utf8)).flatMap(os(inConfig:))
    }
}
