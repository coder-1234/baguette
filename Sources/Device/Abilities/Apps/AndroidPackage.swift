import Foundation

/// An Android app file on the host — an `.apk` the user drops onto an
/// Android device to install it. Like `AppBundle`, `at(_:)` classifies
/// purely by extension so the serve route can reject before reading the
/// upload, and `installArguments` projects the argv tail for
/// `adb -s <serial> install -r <path>`. The adapter (`AdbPackages`)
/// checks `isArchive` against the staged bytes, then runs adb.
public struct AndroidPackage: Equatable, Sendable {
    public let path: URL
    /// Grant every runtime permission the manifest asks for (`-g`), as
    /// plugin installs of CI builds do so tests skip permission prompts.
    public let grantsPermissions: Bool

    public init(path: URL, grantsPermissions: Bool = false) {
        self.path = path
        self.grantsPermissions = grantsPermissions
    }

    public static func at(_ path: URL) -> AndroidPackage? {
        guard path.pathExtension.lowercased() == "apk" else { return nil }
        return AndroidPackage(path: path)
    }

    /// `-r` installs over a copy already there, as a rebuilt app is
    /// dropped again and again.
    public func installArguments(serial: String) -> [String] {
        ["-s", serial, "install", "-r"] + (grantsPermissions ? ["-g"] : []) + [path.path]
    }

    /// Whether the bytes open as a zip (`PK\3\4`), as every APK does —
    /// an error page saved as `.apk` is refused before adb sees it.
    public static func isArchive(_ header: Data) -> Bool {
        header.starts(with: [0x50, 0x4B, 0x03, 0x04])
    }
}
