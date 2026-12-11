import Foundation
import Mockable

/// A device's own command line: on Android its `adb shell`, on a simulator
/// the `simctl` subcommands that act on it. One way in for every feature a
/// typed route doesn't cover yet — launch, deep link, permissions,
/// uninstall, the UI dump. The device is fixed by whoever made the shell;
/// a caller names only the command.
@Mockable
public protocol Shell: Sendable {
    /// Which commands this device's shell takes.
    var rules: ShellCommand.Rules { get }
    func run(_ command: ShellCommand) async throws -> ShellOutput
}

/// What a command printed (stdout and stderr together) and how it exited.
public struct ShellOutput: Equatable, Sendable {
    public let status: Int32
    public let output: String
    /// Whether `output` was cut at the shell's limit.
    public let truncated: Bool

    public init(status: Int32, output: String, truncated: Bool) {
        self.status = status
        self.output = output
        self.truncated = truncated
    }

    public var json: String {
        let escaped = Self.escape(output)
        return "{\"ok\":true,\"status\":\(status),\"output\":\"\(escaped)\",\"truncated\":\(truncated)}"
    }

    static func escape(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }
}
