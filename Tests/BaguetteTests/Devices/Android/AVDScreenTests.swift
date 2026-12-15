import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies

/// An AVD's config.ini, read for the screen it was made with.
@Suite("AVDScreen")
struct AVDScreenTests {
    @Test func `should read a tablet's landscape screen from its config`() {
        let screen = AVDScreen.pixels(inConfig: "hw.device.name=pixel_tablet\nhw.lcd.width=2560\nhw.lcd.height=1600\n")
        #expect(screen?.width == 2560)
        #expect(screen?.height == 1600)
    }

    @Test func `should read the screen when the config spaces its equals signs`() {
        let screen = AVDScreen.pixels(inConfig: "hw.lcd.width = 1280\nhw.lcd.height = 800\n")
        #expect(screen?.width == 1280)
        #expect(screen?.height == 800)
    }

    @Test func `should know no screen when the config names none`() {
        #expect(AVDScreen.pixels(inConfig: "target=android-36\nhw.lcd.width=1080\n") == nil)
    }

    @Test func `should know a foldable by its hinge sensor`() {
        #expect(AVDScreen.hasHinge(inConfig: "hw.lcd.width = 1038\nhw.sensor.hinge = yes\n"))
    }

    @Test func `should know a phone without a hinge sensor folds not`() {
        #expect(!AVDScreen.hasHinge(inConfig: "hw.sensor.hinge = no\n"))
        #expect(!AVDScreen.hasHinge(inConfig: "hw.lcd.width = 1080\n"))
    }
}
