import Foundation
import Mockable

/// A device's files, read and written whole — what a command left on it (a
/// screen recording, a heap dump, an app's database) or what one will need.
/// The device is fixed by whoever made it; a caller names only the path.
@Mockable
public protocol Files: Sendable {
    func read(_ path: String) async throws -> Data
    func write(_ data: Data, to path: String) async throws
}

/// Why a device's file wasn't read or written.
public enum FilesError: Error, Equatable, CustomStringConvertible {
    /// The path leads outside what the device may reach.
    case outside(String)
    /// The device said why.
    case failed(String)
    /// The file is bigger than one answer carries.
    case tooLarge(Int)

    public var description: String {
        switch self {
        case .outside(let path): "not the device's file: \(path)"
        case .failed(let why): why
        case .tooLarge(let most): "file larger than \(most) bytes"
        }
    }
}

/// The most bytes one file read or written carries.
public let mostFileBytes = 512 * 1024 * 1024

/// An emulator's files through adb, by way of a Mac file that goes once
/// done: `adb pull` out, `adb push` in — binary-safe, and their exit status,
/// unlike `exec-out`'s, says whether it worked.
public struct AndroidFiles: Files {
    private let serial: String
    private let adb: URL
    private let makeSubprocess: @Sendable () -> any Subprocess

    public init(serial: String, adb: URL,
                makeSubprocess: @escaping @Sendable () -> any Subprocess = { HostSubprocess() }) {
        self.serial = serial
        self.adb = adb
        self.makeSubprocess = makeSubprocess
    }

    public func read(_ path: String) async throws -> Data {
        let local = Self.scratch()
        defer { try? FileManager.default.removeItem(at: local) }
        try await run(["-s", serial, "pull", path, local.path])
        let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? Int) ?? 0
        guard size <= mostFileBytes else { throw FilesError.tooLarge(mostFileBytes) }
        guard let data = FileManager.default.contents(atPath: local.path) else { throw FilesError.failed("no file pulled: \(path)") }
        return data
    }

    public func write(_ data: Data, to path: String) async throws {
        let local = Self.scratch()
        defer { try? FileManager.default.removeItem(at: local) }
        do { try data.write(to: local) } catch { throw FilesError.failed("couldn't stage \(path): \(error.localizedDescription)") }
        try await run(["-s", serial, "push", local.path, path])
    }

    private static func scratch() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("baguette-file-\(UUID().uuidString)")
    }

    private func run(_ arguments: [String]) async throws {
        let subprocess = makeSubprocess(), adb = adb
        let said = Bytes()
        let status: Int32 = try await withCheckedThrowingContinuation { done in
            do {
                try subprocess.run(executable: adb, arguments: arguments, onBytes: { said.append($0) }, onExit: { status in
                    withExtendedLifetime(subprocess) {}
                    done.resume(returning: status)
                })
            } catch {
                done.resume(throwing: error)
            }
        }
        guard status == 0 else {
            throw FilesError.failed(String(decoding: said.value.prefix(2048), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

/// A simulator's files, which are the Mac's: anything in the device's data,
/// a relative path in its own folder — where its shell commands write.
public struct SimulatorFiles: Files {
    private let data: URL
    private let folder: URL

    public init(udid: String, deviceSetPath: String?) {
        folder = SubprocessShell.folder(udid: udid, deviceSetPath: deviceSetPath)
        data = folder.deletingLastPathComponent().deletingLastPathComponent()
    }

    public func read(_ path: String) async throws -> Data {
        let file = try resolve(path)
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard size <= mostFileBytes else { throw FilesError.tooLarge(mostFileBytes) }
        do { return try Data(contentsOf: file) } catch { throw FilesError.failed("no such file: \(path)") }
    }

    public func write(_ data: Data, to path: String) async throws {
        let file = try resolve(path)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        } catch {
            throw FilesError.failed("couldn't write \(path): \(error.localizedDescription)")
        }
    }

    private func resolve(_ path: String) throws -> URL {
        guard !path.isEmpty, !path.hasPrefix("~") else { throw FilesError.outside(path) }
        let file = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path))
            .standardizedFileURL.resolvingSymlinksInPath()
        let root = data.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        guard file.path.hasPrefix(root) else { throw FilesError.outside(path) }
        return file
    }
}

private final class Bytes: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var cut = false
    var over: Bool { lock.withLock { cut } }
    /// False once the bytes pass `mostFileBytes`.
    @discardableResult
    func append(_ bytes: Data) -> Bool {
        lock.withLock {
            guard !cut else { return false }
            if data.count + bytes.count > mostFileBytes { cut = true; data = Data(); return false }
            data.append(bytes)
            return true
        }
    }
    var value: Data { lock.withLock { data } }
}
