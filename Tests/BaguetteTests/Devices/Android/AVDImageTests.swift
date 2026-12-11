import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies

/// An AVD's config.ini, read for the Android version it runs.
@Suite("AVDImage")
struct AVDImageTests {
    @Test func `should name the OS Android 16 when the AVD targets API 36`() {
        #expect(AVDImage.os(inConfig: "hw.lcd.density=420\ntarget=android-36\n") == "Android 16")
    }

    @Test func `should read the system image when there is no target`() {
        #expect(AVDImage.os(inConfig: "image.sysdir.1=system-images/android-35/google_apis/arm64-v8a/\n") == "Android 15")
    }

    @Test func `should name minor and extension levels by their major release`() {
        #expect(AVDImage.os(inConfig: "target=android-36.1\n") == "Android 16")
        #expect(AVDImage.os(inConfig: "target=android-34-ext12\n") == "Android 14")
    }

    @Test func `should name an unknown API level by its number`() {
        #expect(AVDImage.os(inConfig: "target=android-37\n") == "Android API 37")
    }

    @Test func `should name no OS for a preview codename or a missing image`() {
        #expect(AVDImage.os(inConfig: "target=android-Baklava\n") == nil)
        #expect(AVDImage.os(inConfig: "hw.ramSize=2048\n") == nil)
    }
}
