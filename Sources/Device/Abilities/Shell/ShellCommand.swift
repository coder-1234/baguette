import Foundation

/// A command a caller asks a device's shell to run, held to its platform's
/// rules before anything reaches the device. On Android any `adb shell` line
/// is taken but the few that restart or wipe the emulator, or reach the Mac
/// behind it (`10.0.2.2`). On a simulator only the `simctl` subcommands that
/// act on that one device are taken, and none naming a file on the Mac.
/// The rules guard against mistakes, not a determined caller.
public struct ShellCommand: Equatable, Sendable {
    /// Which rules a command is held to.
    public enum Rules: Sendable {
        /// `adb -s <serial> shell <words…>`
        case android
        /// `xcrun simctl <subcommand> <udid> <words…>`
        case simulator
    }

    /// The most characters a command may carry, all words together.
    public static let longest = 8 * 1024

    public let words: [String]

    public init(_ words: [String], on rules: Rules) throws {
        guard let first = words.first, !first.trimmingCharacters(in: .whitespaces).isEmpty
        else { throw ShellRefusal.empty }
        guard words.reduce(0, { $0 + $1.count }) <= Self.longest else { throw ShellRefusal.tooLong }
        switch rules {
        case .android: try Self.checkAndroid(words)
        case .simulator: try Self.checkSimulator(words)
        }
        self.words = words
    }

    // MARK: - Android

    /// Words that end an emulator's run, its lease, or take its root.
    static let refusedAndroid: Set<String> = [
        "reboot", "shutdown", "setprop", "stop", "start", "su", "wipe", "recovery",
    ]

    private static func checkAndroid(_ words: [String]) throws {
        let line = words.joined(separator: " ")
        if line.contains("10.0.2.2") { throw ShellRefusal.refused("reaching the Mac (10.0.2.2)") }
        for segment in segments(of: line) {
            guard let head = segment.first else { continue }
            if refusedAndroid.contains(head) { throw ShellRefusal.refused(head) }
            if head == "svc", segment.dropFirst().first == "power" { throw ShellRefusal.refused("svc power") }
            if head == "rm", segment.contains(where: { $0.hasPrefix("-") && $0.contains("r") }),
               segment.contains("/") || segment.contains("/*") {
                throw ShellRefusal.refused("rm -r /")
            }
        }
    }

    /// The line split into the commands the device's shell would run: at
    /// `;`, `&`, `|`, newlines, backticks and `$(`, each its words.
    static func segments(of line: String) -> [[String]] {
        var text = line.replacingOccurrences(of: "$(", with: "\n")
        for separator in [";", "&", "|", "`", "(", ")"] {
            text = text.replacingOccurrences(of: separator, with: "\n")
        }
        return text.split(whereSeparator: \.isNewline).map {
            $0.split(whereSeparator: \.isWhitespace).map(String.init)
        }
    }

    // MARK: - simulator

    /// The `simctl` subcommands that act on the one device and nothing else.
    public static let allowedSimulator: Set<String> = [
        "launch", "terminate", "uninstall", "openurl", "listapps", "appinfo", "privacy", "pbpaste", "ui",
    ]

    private static func checkSimulator(_ words: [String]) throws {
        let subcommand = words[0]
        guard allowedSimulator.contains(subcommand) else { throw ShellRefusal.refused(subcommand) }
        for word in words.dropFirst() {
            if word.hasPrefix("/") || word.hasPrefix("~") || word.hasPrefix("file:")
                || word.hasPrefix("--stdout") || word.hasPrefix("--stderr") || word.hasPrefix("--console") {
                throw ShellRefusal.refused(word)
            }
        }
    }
}

/// Why a command was refused before it reached the device.
public enum ShellRefusal: Error, Equatable, CustomStringConvertible {
    case empty
    case tooLong
    case refused(String)
    case timedOut

    public var description: String {
        switch self {
        case .timedOut: "command didn't finish in time"
        case .empty: "no command"
        case .tooLong: "command longer than \(ShellCommand.longest) characters"
        case .refused(let what): "not allowed: \(what)"
        }
    }
}
