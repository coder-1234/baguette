import BaguetteDevice
import Foundation

/// An Android device's log through `adb -s <serial> logcat`, from the next
/// line on (`-T 1`). The same state machine as `SimDeviceLogStream`: one
/// start, an idempotent stop, `onTerminate` exactly once. logcat never ends
/// on its own, so an exit nobody asked for — even a clean one, as when the
/// emulator goes away — ends the stream with an error.
///
/// Levels map by rank onto logcat's priorities (debug → V, info → D,
/// default → I); a bundle id follows that app's pid; a predicate, or a style
/// logcat can't print, is refused rather than ignored.
final class AndroidLogStream: LogStream, @unchecked Sendable {
    private let serial: String
    private let adb: AndroidTool
    private let subprocess: any Subprocess

    private let lock = NSLock()
    private var lineBuffer = LineBuffer()
    private var started = false
    private var stopped = false
    private var onLineCb: (@Sendable (String) -> Void)?
    private var onTermCb: (@Sendable (Error?) -> Void)?

    init(serial: String, adb: AndroidTool, subprocess: any Subprocess = HostSubprocess()) {
        self.serial = serial
        self.adb = adb
        self.subprocess = subprocess
    }

    static func priority(_ level: LogFilter.Level) -> String {
        switch level {
        case .debug: "V"
        case .info: "D"
        case .default: "I"
        }
    }

    private static func format(_ style: LogFilter.Style) throws -> String {
        switch style {
        case .default: return "threadtime"
        case .compact: return "brief"
        default:
            throw LogStreamError.unsupportedFilter(
                reason: "style \(style.rawValue) is not available on Android (use default or compact)")
        }
    }

    // MARK: - LogStream

    func start(
        filter: LogFilter,
        onLine: @escaping @Sendable (String) -> Void,
        onTerminate: @escaping @Sendable (Error?) -> Void
    ) throws {
        lock.lock()
        if started {
            lock.unlock()
            throw LogStreamError.alreadyStarted
        }
        started = true
        lock.unlock()

        let arguments: [String]
        do {
            arguments = try logcatArguments(filter)
        } catch {
            lock.withLock { started = false }
            throw error
        }

        lock.withLock {
            onLineCb = onLine
            onTermCb = onTerminate
        }
        do {
            try subprocess.run(
                executable: adb.executable,
                arguments: arguments,
                onBytes: { [weak self] bytes in self?.consume(bytes) },
                onExit: { [weak self] code in self?.handleExit(code) }
            )
        } catch {
            lock.withLock {
                onLineCb = nil
                onTermCb = nil
                started = false
            }
            throw LogStreamError.spawnFailed(reason: error.localizedDescription)
        }
        log("[logs] logcat spawned for serial=\(serial)")
    }

    func stop() {
        lock.lock()
        guard started, !stopped else { lock.unlock(); return }
        stopped = true
        let term = onTermCb
        onLineCb = nil
        onTermCb = nil
        lock.unlock()

        subprocess.terminate()
        term?(nil)
    }

    // MARK: - private

    private func logcatArguments(_ filter: LogFilter) throws -> [String] {
        if filter.predicate != nil {
            throw LogStreamError.unsupportedFilter(
                reason: "predicate is not available on Android (filter by bundleId or level)")
        }
        var arguments = ["-s", serial, "logcat", "-v", try Self.format(filter.style), "-T", "1"]
        if let bundleId = filter.bundleId {
            arguments.append("--pid=\(try pid(of: bundleId))")
        }
        return arguments + ["*:\(Self.priority(filter.level))"]
    }

    /// The app's pid, from `pidof` — which exits 1 when it isn't running.
    private func pid(of bundleId: String) throws -> String {
        let output = try? adb.runAndWait(["-s", serial, "shell", "pidof", bundleId])
        let pid = output.flatMap {
            String(decoding: $0, as: UTF8.self).split(whereSeparator: \.isWhitespace).first.map(String.init)
        }
        guard let pid, Int(pid) != nil else { throw LogStreamError.appNotRunning(bundleId: bundleId) }
        return pid
    }

    private func consume(_ bytes: Data) {
        lock.lock()
        guard !stopped, let cb = onLineCb else {
            lock.unlock()
            return
        }
        let lines = lineBuffer.append(bytes)
        lock.unlock()
        for line in lines { cb(line) }
    }

    private func handleExit(_ status: Int32) {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        let term = onTermCb
        onLineCb = nil
        onTermCb = nil
        lock.unlock()

        term?(status == 0 ? LogStreamError.streamEnded : LogStreamError.nonZeroExit(code: status))
    }
}
