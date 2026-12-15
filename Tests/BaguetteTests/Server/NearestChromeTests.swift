import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// An Android screen borrows the installed Apple chrome nearest its shape.
@Suite("Nearest chrome")
struct NearestChromeTests {
    @Test func `should frame a landscape tablet in an iPad`() {
        let chromes = installed(["iPhone 17", "iPhone 17 Pro Max", "iPad mini (A17 Pro)", "iPad Pro 13-inch (M5)"])
        #expect(Server.nearestChrome(width: 2560, height: 1600, chromes: chromes) == "iPad mini (A17 Pro)")
    }

    @Test func `should frame a tall phone in an iPhone`() {
        let chromes = installed(["iPhone 17", "iPad mini (A17 Pro)"])
        #expect(Server.nearestChrome(width: 1080, height: 2424, chromes: chromes) == "iPhone 17")
    }

    @Test func `should frame a square unfolded screen in the squarest iPad`() {
        let chromes = installed(["iPhone 17", "iPad mini (A17 Pro)", "iPad Pro 13-inch (M5)"])
        #expect(Server.nearestChrome(width: 2076, height: 2152, chromes: chromes) == "iPad Pro 13-inch (M5)")
    }

    @Test func `should offer no chrome when none is installed`() {
        #expect(Server.nearestChrome(width: 1080, height: 2424, chromes: installed([])) == nil)
    }

    private func installed(_ names: [String]) -> MockChromes {
        let chromes = MockChromes()
        given(chromes).assets(forDeviceName: .any).willProduce { names.contains($0) ? Self.assets : nil }
        return chromes
    }

    private static let assets = DeviceChromeAssets(
        chrome: DeviceChrome(
            identifier: "any", screenInsets: Insets(top: 0, left: 0, bottom: 0, right: 0),
            outerCornerRadius: 0, buttons: [], compositeImageName: nil,
            devicePadding: Insets(top: 0, left: 0, bottom: 0, right: 0)),
        composite: ChromeImage(data: Data(), size: Size(width: 1, height: 1)),
        bareComposite: ChromeImage(data: Data(), size: Size(width: 1, height: 1)),
        buttonImages: [:],
        buttonMargins: Insets(top: 0, left: 0, bottom: 0, right: 0))
}
