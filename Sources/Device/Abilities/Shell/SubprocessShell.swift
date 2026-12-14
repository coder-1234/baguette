import Foundation

/// A `Shell` as one child per command: the device's own prefix (`adb -s
/// <serial> shell`, `xcrun simctl <sub> <udid>`) then the caller's words.
/// The child is stopped when it runs past `timeout`; its output is kept to
/// `mostOutput` bytes.
public struct SubprocessShell: Shell {
    public let rules: ShellCommand.Rules
    private let executable: URL
    private let argv: @Sendable ([String]) -> [String]
    private let timeout: TimeInterval
    private let mostOutput: Int
    private let makeSubprocess: @Sendable () -> any Subprocess

    public static let defaultTimeout: TimeInterval = 30
    public static let defaultMostOutput = 1024 * 1024

    public static func android(
        serial: String, adb: URL, timeout: TimeInterval = defaultTimeout, mostOutput: Int = defaultMostOutput,
        makeSubprocess: @escaping @Sendable () -> any Subprocess = { HostSubprocess() }
    ) -> SubprocessShell {
        // The device's own `timeout` stops the whole line on the emulator;
        // ending the local adb alone would leave it running there.
        let seconds = String(Int(timeout.rounded(.up)))
        return SubprocessShell(rules: .android, executable: adb, argv: { words in
            let line = words.joined(separator: " ")
            return ["-s", serial, "shell", "timeout", "-s", "KILL", seconds, "sh", "-c",
                    "'" + line.replacingOccurrences(of: "'", with: #"'\''"#) + "'"]
        }, timeout: timeout, mostOutput: mostOutput, makeSubprocess: makeSubprocess)
    }

    public static func simulator(
        udid: String, deviceSetPath: String?, timeout: TimeInterval = defaultTimeout,
        mostOutput: Int = defaultMostOutput,
        xcrun: URL = URL(fileURLWithPath: "/usr/bin/xcrun"),
        makeSubprocess: @escaping @Sendable () -> any Subprocess = { HostSubprocess() }
    ) -> SubprocessShell {
        let set = deviceSetPath.map { ["--set", $0] } ?? []
        return SubprocessShell(
            rules: .simulator, executable: xcrun,
            argv: { words in ["simctl"] + set + [words[0], udid] + words.dropFirst() },
            timeout: timeout, mostOutput: mostOutput, makeSubprocess: makeSubprocess)
    }

    public func run(_ command: ShellCommand) async throws -> ShellOutput {
        let (executable, arguments, timeout, most) = (executable, argv(command.words), timeout, mostOutput)
        let subprocess = makeSubprocess()
        let collected = Collected(most: most)
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<ShellOutput, any Error>) in
            let once = Once(done)
            do {
                try subprocess.run(
                    executable: executable, arguments: arguments,
                    onBytes: { collected.append($0) },
                    onExit: { status in
                        withExtendedLifetime(subprocess) {}
                        let (data, cut) = collected.value
                        once.resume(.success(ShellOutput(
                            status: status, output: String(decoding: data, as: UTF8.self), truncated: cut)))
                    })
            } catch {
                once.resume(.failure(error))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.resume(.failure(ShellRefusal.timedOut)) { subprocess.terminate() }
            }
        }
    }
}

private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private let most: Int
    private var data = Data()
    private var cut = false
    init(most: Int) { self.most = most }
    func append(_ bytes: Data) {
        lock.withLock {
            let room = most - data.count
            if bytes.count > room { cut = true; if room > 0 { data.append(bytes.prefix(room)) } } else { data.append(bytes) }
        }
    }
    var value: (Data, Bool) { lock.withLock { (data, cut) } }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<ShellOutput, any Error>?
    init(_ c: CheckedContinuation<ShellOutput, any Error>) { continuation = c }
    @discardableResult
    func resume(_ result: Result<ShellOutput, any Error>) -> Bool {
        guard let c = lock.withLock({ () -> CheckedContinuation<ShellOutput, any Error>? in
            defer { continuation = nil }; return continuation
        }) else { return false }
        c.resume(with: result)
        return true
    }
}
