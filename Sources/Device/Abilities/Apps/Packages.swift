import Foundation
import Mockable

/// The packages installed on an Android device — its apps, as Android
/// names them. Installing an `AndroidPackage` adds to the collection.
/// Apart from `Apps` because what lands differs (`.apk`, not `.ipa` /
/// `.app`) and so does who takes it: an iOS device has no packages, an
/// Android device no `Apps`, so each refuses the other's file by name.
@Mockable
public protocol Packages: Sendable {
    /// Install the package, replacing a copy already there. Throws
    /// `PackagesError.notAnArchive` when its bytes aren't a zip, and
    /// `.installFailed` with the device's reason when it refuses.
    func install(_ package: AndroidPackage) async throws
}

public enum PackagesError: Error, Equatable, CustomStringConvertible {
    case notAnArchive
    /// The device's own line, e.g. `Failure [INSTALL_FAILED_OLDER_SDK]`.
    case installFailed(message: String)

    public var description: String {
        switch self {
        case .notAnArchive: "not an Android package (no zip header)"
        case .installFailed(let message): message
        }
    }
}
