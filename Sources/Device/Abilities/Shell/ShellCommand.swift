import Foundation

/// A command a caller asks a device's shell to run, held to its platform's
/// rules before anything reaches the device. The device is the caller's to
/// break — it is wiped before anyone leases it again — so the rules keep out
/// only what reaches past it: on Android powering the emulator off (the
/// lease would be stranded) or reaching the Mac behind it (`10.0.2.2`); on a
/// simulator the `simctl` subcommands that change the simulators the Mac
/// keeps or run a Mac program, and any file outside the device's own folder.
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

    /// The most seconds a caller may give one command: long enough to record
    /// the screen or dump a heap.
    public static let longestTimeout: TimeInterval = 300

    public let words: [String]
    /// The seconds the caller gave it; nil for the shell's own default.
    public let timeout: TimeInterval?

    public init(_ words: [String], on rules: Rules, timeout: TimeInterval? = nil) throws {
        guard let first = words.first, !first.trimmingCharacters(in: .whitespaces).isEmpty
        else { throw ShellRefusal.empty }
        guard words.reduce(0, { $0 + $1.count }) <= Self.longest else { throw ShellRefusal.tooLong }
        switch rules {
        case .android: try Self.checkAndroid(words)
        case .simulator: try Self.checkSimulator(words)
        }
        self.words = words
        self.timeout = timeout.map { min(max($0, 1), Self.longestTimeout) }
    }

    // MARK: - Android

    private static func checkAndroid(_ words: [String]) throws {
        let line = words.joined(separator: " ")
        if line.contains("10.0.2.2") { throw ShellRefusal.refused("reaching the Mac (10.0.2.2)") }
        if line.contains("sys.powerctl") { throw ShellRefusal.refused("powering the emulator off") }
        for segment in segments(of: line) {
            guard let head = segment.first else { continue }
            let rest = segment.dropFirst()
            if head == "shutdown" || (head == "reboot" && rest.contains("-p"))
                || (head == "svc" && rest.first == "power" && rest.dropFirst().first == "shutdown") {
                throw ShellRefusal.refused("powering the emulator off")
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

    /// The `simctl` subcommands that change the simulators the Mac keeps,
    /// reach past the one device, or run a Mac program.
    public static let refusedSimulator: Set<String> = [
        "create", "clone", "delete", "rename", "erase", "boot", "shutdown", "pair", "unpair",
        "pair_activate", "runtime", "upgrade", "spawn", "diagnose",
    ]

    private static func checkSimulator(_ words: [String]) throws {
        let subcommand = words[0]
        if refusedSimulator.contains(subcommand) { throw ShellRefusal.refused(subcommand) }
        for word in words.dropFirst() {
            let value = word.hasPrefix("-") ? String(word.split(separator: "=", maxSplits: 1).dropFirst().first ?? "") : word
            if value.hasPrefix("/") || value.hasPrefix("~") || value.hasPrefix("file:")
                || value.split(separator: "/").contains("..") {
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
