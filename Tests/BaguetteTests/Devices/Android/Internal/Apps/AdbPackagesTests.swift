import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// Installing an `.apk` on an Android device through `adb install`, with
/// adb's child process stood in for.
@Suite("AdbPackages")
struct AdbPackagesTests {
    private func packages(_ fake: FakeDevicectl) -> AdbPackages {
        AdbPackages(serial: "emulator-5554",
                    adb: AndroidTool(executable: URL(fileURLWithPath: "/opt/homebrew/bin/adb"), makeSubprocess: fake.make))
    }

    private func staged(_ bytes: [UInt8]) throws -> AndroidPackage {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("adb-packages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("app.apk")
        try Data(bytes).write(to: url)
        return AndroidPackage(path: url)
    }

    @Test func `should install a package over an existing copy on the device`() async throws {
        let fake = FakeDevicectl()
        fake.output = Data("Performing Streamed Install\nSuccess\n".utf8)
        let package = try staged([0x50, 0x4B, 0x03, 0x04])

        try await packages(fake).install(package)

        #expect(fake.arguments == [["-s", "emulator-5554", "install", "-r", package.path.path]])
    }

    @Test func `should refuse a package that isn't a zip without asking the device`() async throws {
        let fake = FakeDevicectl()
        let package = try staged(Array("not an apk".utf8))

        await #expect(throws: PackagesError.notAnArchive) { try await packages(fake).install(package) }

        #expect(fake.arguments.isEmpty)
    }

    @Test func `should say why the device refused a package`() async throws {
        let fake = FakeDevicectl()
        fake.status = 1
        fake.output = Data("Performing Streamed Install\nadb: failed to install /var/folders/T/baguette-upload-1/app.apk: Failure [INSTALL_FAILED_OLDER_SDK]\n".utf8)
        let package = try staged([0x50, 0x4B, 0x03, 0x04])

        await #expect(throws: PackagesError.installFailed(message: "Failure [INSTALL_FAILED_OLDER_SDK]")) {
            try await packages(fake).install(package)
        }
    }

    @Test func `should pass on adb's own line when the device gives no reason`() async throws {
        let fake = FakeDevicectl()
        fake.status = 1
        fake.output = Data("adb: device 'emulator-5554' not found\n".utf8)
        let package = try staged([0x50, 0x4B, 0x03, 0x04])

        await #expect(throws: PackagesError.installFailed(message: "adb: device 'emulator-5554' not found")) {
            try await packages(fake).install(package)
        }
    }

    @Test func `should say why the device refused a package when adb still exits cleanly`() async throws {
        let fake = FakeDevicectl()
        fake.output = Data("Failure [INSTALL_FAILED_INVALID_APK]\n".utf8)
        let package = try staged([0x50, 0x4B, 0x03, 0x04])

        await #expect(throws: PackagesError.installFailed(message: "Failure [INSTALL_FAILED_INVALID_APK]")) {
            try await packages(fake).install(package)
        }
    }
}
