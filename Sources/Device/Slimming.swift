import Foundation

/// Slim or full: a slim copy runs with the background services a test
/// doesn't need switched off, so a Mac holds more of them; a full copy is
/// the device as it ships.
public enum Variant: String, Sendable, CaseIterable {
    case slim
    case full
}

/// Which device types this Mac slims, and with what tool. Read from
/// `~/.baguette/slim.json`; a missing or unreadable file, `"enabled": false`,
/// a type not on the list or a platform without a tool all mean full.
public struct Slimming: Sendable, Equatable {
    /// The program that slims one platform's copies, pinned to a version.
    public struct Tool: Sendable, Equatable {
        public let name: String
        public let version: String
        public let path: String
        public let profile: String?

        /// `simslim@0.19.1`: what a slim device's listing names.
        public var label: String { "\(name)@\(version)" }
    }

    /// One slimmable type: a platform, a form factor, and the OS versions
    /// (by prefix, `iOS 18.`) that passed the checks.
    struct SlimType: Sendable, Equatable {
        let platform: DeviceKind.Platform
        let formFactor: FormFactor?
        let os: [String]
    }

    public let enabled: Bool
    let tools: [DeviceKind.Platform: Tool]
    let types: [SlimType]

    public static let off = Slimming(enabled: false, tools: [:], types: [])

    public static var standardFile: URL {
        let home = ProcessInfo.processInfo.environment["BAGUETTE_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSHomeDirectory() + "/.baguette"
        return URL(fileURLWithPath: home).appendingPathComponent("slim.json")
    }

    /// This Mac's settings, read once when serving starts.
    public static let standard = load(from: standardFile)

    public static func load(from file: URL) -> Slimming {
        (try? Data(contentsOf: file)).map(parse) ?? .off
    }

    public static func parse(_ data: Data) -> Slimming {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .off }
        var tools: [DeviceKind.Platform: Tool] = [:]
        for (key, value) in json["tools"] as? [String: [String: Any]] ?? [:] {
            guard let platform = DeviceKind.Platform(rawValue: key),
                  let name = value["name"] as? String, let version = value["version"] as? String,
                  let path = value["path"] as? String else { continue }
            tools[platform] = Tool(name: name, version: version, path: path, profile: value["profile"] as? String)
        }
        let types: [SlimType] = (json["types"] as? [[String: Any]] ?? []).compactMap {
            guard let platform = ($0["platform"] as? String).flatMap(DeviceKind.Platform.init(rawValue:)) else { return nil }
            return SlimType(platform: platform,
                            formFactor: ($0["formFactor"] as? String).flatMap(FormFactor.init(rawValue:)),
                            os: $0["os"] as? [String] ?? [])
        }
        return Slimming(enabled: json["enabled"] as? Bool ?? false, tools: tools, types: types)
    }

    public func tool(for platform: DeviceKind.Platform) -> Tool? { tools[platform] }

    /// Whether new copies of `template` come up slim.
    public func allows(_ template: Template) -> Bool {
        guard enabled, tools[template.platform] != nil else { return false }
        let formFactor = FormFactor.of(template.model, template.id)
        return types.contains { type in
            type.platform == template.platform
                && (type.formFactor == nil || type.formFactor == formFactor)
                && type.os.contains { template.os?.hasPrefix($0) == true }
        }
    }
}
