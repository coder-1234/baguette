import Foundation

/// A `Shell` as one child per command: the device's own prefix (`adb -s
/// <serial> shell`, `xcrun simctl <sub> <udid>`) then the caller's words.
/// A child that runs past its time — the command's own, else `timeout` — is
/// interrupted, as Ctrl-C would, so a recording it was making is finished
/// and what it printed comes back; one still running `grace` later is
/// killed. Its output is kept to `mostOutput` bytes. A simulator's commands
/// run in the device's own folder, inside its data, so a file one writes
/// stays with the device and goes when the device is erased.
public struct SubprocessShell: Shell {
    public let rules: ShellCommand.Rules
    private let executable: URL
    private let argv: @Sendable ([String], TimeInterval) -> [String]
    private let timeout: TimeInterval
    private let grace: TimeInterval
    private let folder: URL?
    private let mostOutput: Int
    private let makeSubprocess: @Sendable () -> any Subprocess

    public static let defaultTimeout: TimeInterval = 30
    public static let defaultMostOutput = 1024 * 1024
    public static let defaultGrace: TimeInterval = 5

    public static func android(
        serial: String, adb: URL, timeout: TimeInterval = defaultTimeout, mostOutput: Int = defaultMostOutput,
        grace: TimeInterval = defaultGrace,
        makeSubprocess: @escaping @Sendable () -> any Subprocess = { HostSubprocess() }
    ) -> SubprocessShell {
        // The device's own `timeout` stops the whole line on the emulator —
        // ending the local adb alone would leave it running there — first as
        // Ctrl-C, so `screenrecord` closes its file, then for good.
        let kill = String(Int(grace.rounded(.up)))
        return SubprocessShell(rules: .android, executable: adb, argv: { words, seconds in
            let line = words.joined(separator: " ")
            return ["-s", serial, "shell", "timeout", "-s", "INT", "-k", kill, String(Int(seconds.rounded(.up))),
                    "sh", "-c", "'" + line.replacingOccurrences(of: "'", with: #"'\''"#) + "'"]
        }, timeout: timeout, grace: grace, folder: nil, mostOutput: mostOutput, makeSubprocess: makeSubprocess)
    }

    public static func simulator(
        udid: String, deviceSetPath: String?, timeout: TimeInterval = defaultTimeout,
        mostOutput: Int = defaultMostOutput, grace: TimeInterval = defaultGrace,
        xcrun: URL = URL(fileURLWithPath: "/usr/bin/xcrun"),
        makeSubprocess: @escaping @Sendable () -> any Subprocess = { HostSubprocess() }
    ) -> SubprocessShell {
        let set = deviceSetPath.map { ["--set", $0] } ?? []
        return SubprocessShell(
            rules: .simulator, executable: xcrun,
            argv: { words, _ in ["simctl"] + set + [words[0], udid] + words.dropFirst() },
            timeout: timeout, grace: grace, folder: folder(udid: udid, deviceSetPath: deviceSetPath),
            mostOutput: mostOutput, makeSubprocess: makeSubprocess)
    }

    /// A simulator's own folder on the Mac, inside its data: erasing the
    /// device empties it.
    public static func folder(udid: String, deviceSetPath: String?) -> URL {
        let set = deviceSetPath.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        return set.appendingPathComponent(udid).appendingPathComponent("data/tmp/baguette")
    }

    public func run(_ command: ShellCommand) async throws -> ShellOutput {
        let seconds = command.timeout ?? timeout
        let (executable, arguments, grace, folder, most) = (executable, argv(command.words, seconds), grace, folder, mostOutput)
        let subprocess = makeSubprocess()
        let collected = Collected(most: most)
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<ShellOutput, any Error>) in
            let once = Once(done)
            let onExit: @Sendable (Int32) -> Void = { status in
                withExtendedLifetime(subprocess) {}
                let (data, cut) = collected.value
                once.resume(.success(ShellOutput(
                    status: status, output: String(decoding: data, as: UTF8.self), truncated: cut)))
            }
            do {
                if let folder {
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try subprocess.run(
                        executable: executable, arguments: arguments, workingDirectory: folder,
                        environment: ProcessInfo.processInfo.environment, stdin: Data(),
                        onBytes: { collected.append($0) }, onExit: onExit)
                } else {
                    try subprocess.run(
                        executable: executable, arguments: arguments,
                        onBytes: { collected.append($0) }, onExit: onExit)
                }
            } catch {
                once.resume(.failure(error))
                return
            }
            // The device's own deadline (Android) comes first; this one is for
            // a child that outlives it.
            let local = folder == nil ? seconds + grace + 1 : seconds
            DispatchQueue.global().asyncAfter(deadline: .now() + local) {
                guard !once.done else { return }
                subprocess.interrupt()
                DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
                    if once.resume(.failure(ShellRefusal.timedOut)) { subprocess.kill() }
                }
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
    var done: Bool { lock.withLock { continuation == nil } }
    @discardableResult
    func resume(_ result: Result<ShellOutput, any Error>) -> Bool {
        guard let c = lock.withLock({ () -> CheckedContinuation<ShellOutput, any Error>? in
            defer { continuation = nil }; return continuation
        }) else { return false }
        c.resume(with: result)
        return true
    }
}
