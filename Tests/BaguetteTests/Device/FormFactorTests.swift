import Testing
@testable import BaguetteDevice

struct FormFactorTests {
    @Test func `should tell phones from tablets by name`() {
        #expect(FormFactor.of("iPhone", "com.apple.CoreSimulator.SimDeviceType.iPhone-16") == .phone)
        #expect(FormFactor.of("iPad", "iPad Pro 13-inch (M4)") == .tablet)
        #expect(FormFactor.of("Simmer_API36_Pixel9") == .phone)
        #expect(FormFactor.of("Pixel_Tablet_API_34") == .tablet)
    }

    @Test func `should leave an unknown device unknown`() {
        #expect(FormFactor.of("Medium_Device_API_35", nil) == nil)
        #expect(FormFactor.of(nil) == nil)
    }
}
