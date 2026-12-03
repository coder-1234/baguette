import BaguetteDevice
import Foundation

/// An Android device's packages through `adb install -r`. adb can exit 0
/// and still print `Failure [INSTALL_FAILED_…]`, so the output is read as
/// well as the status. A large app on a slow emulator takes minutes, so
/// adb is given up to `timeout` (15 min, as long as callers wait).
struct AdbPackages: Packages {
    private let serial: String
    private let adb: AndroidTool

    init(serial: String, adb: AndroidTool, timeout: TimeInterval = 15 * 60) {
        self.serial = serial
        self.adb = adb.waiting(upTo: timeout)
    }

    func install(_ package: AndroidPackage) async throws {
        let header = (try? FileHandle(forReadingFrom: package.path)).flatMap { handle in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 4)
        } ?? Data()
        guard AndroidPackage.isArchive(header) else { throw PackagesError.notAnArchive }

        let (adb, arguments) = (adb, package.installArguments(serial: serial))
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(with: Result { try Self.installed(adb.runAndWait(arguments)) })
            }
        }
    }

    private static func installed(_ run: @autoclosure () throws -> Data) throws {
        let output: Data
        do {
            output = try run()
        } catch AdbError.failed(let status, let message) {
            throw PackagesError.installFailed(message: message.isEmpty ? "adb install exited \(status)" : reason(in: message))
        } catch {
            throw PackagesError.installFailed(message: "\(error)")
        }
        let lines = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline)
        if let failure = lines.last(where: { $0.contains("Failure") }) {
            throw PackagesError.installFailed(message: reason(in: String(failure)))
        }
    }

    /// The device's `Failure [...]`, without adb's lead-in naming the
    /// server's staging path — which means nothing to the caller.
    private static func reason(in line: String) -> String {
        line.range(of: "Failure [").map { String(line[$0.lowerBound...]) } ?? line
    }
}
