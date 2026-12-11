import Testing
import Foundation
@testable import Baguette
@testable import BaguetteDevice

/// Pure-value coverage for `AndroidPackage` — an `.apk` the user drops
/// to install an app on an Android device. Classified by extension
/// before the body is read; its bytes must open as a zip.
@Suite("AndroidPackage")
struct AndroidPackageTests {

    @Test func `should treat an .apk file as an Android package`() {
        let url = URL(fileURLWithPath: "/tmp/app.apk")
        #expect(AndroidPackage.at(url) == AndroidPackage(path: url))
    }

    @Test func `should recognise an .apk whatever the case of its extension`() {
        let url = URL(fileURLWithPath: "/tmp/app.APK")
        #expect(AndroidPackage.at(url) == AndroidPackage(path: url))
    }

    @Test func `should not treat an iOS app as an Android package`() {
        #expect(AndroidPackage.at(URL(fileURLWithPath: "/tmp/MyApp.ipa")) == nil)
    }

    @Test func `should install over an existing copy through the device's adb serial`() {
        let package = AndroidPackage(path: URL(fileURLWithPath: "/tmp/up/app.apk"))
        #expect(package.installArguments(serial: "emulator-5554")
            == ["-s", "emulator-5554", "install", "-r", "/tmp/up/app.apk"])
    }

    @Test func `should grant runtime permissions when the install asks for them`() {
        let package = AndroidPackage(path: URL(fileURLWithPath: "/tmp/up/app.apk"), grantsPermissions: true)
        #expect(package.installArguments(serial: "emulator-5554")
            == ["-s", "emulator-5554", "install", "-r", "-g", "/tmp/up/app.apk"])
    }

    @Test func `should take bytes that open as a zip for a package`() {
        #expect(AndroidPackage.isArchive(Data([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00])))
    }

    @Test func `should not take bytes that don't open as a zip for a package`() {
        #expect(!AndroidPackage.isArchive(Data("<html>not found</html>".utf8)))
        #expect(!AndroidPackage.isArchive(Data([0x50, 0x4B])))
    }
}
