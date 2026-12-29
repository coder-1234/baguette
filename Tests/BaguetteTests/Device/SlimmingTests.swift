import Foundation
import Testing
@testable import BaguetteDevice

/// Which device types this Mac slims, with what tool, read from
/// `~/.baguette/slim.json`.
@Suite("Slimming")
struct SlimmingTests {
    private static let json = """
    {"enabled": true,
     "tools": {"iOS": {"name": "simslim", "version": "0.19.1", "path": "/opt/simslim", "profile": "/opt/simmer-ios.json"}},
     "types": [{"platform": "iOS", "formFactor": "phone", "os": ["iOS 18.", "iOS 26."]}]}
    """
    private static let iPhone18 = Template(id: "T1", platform: .iOS, model: "iPhone 16", os: "iOS 18.6")

    private func slimming(_ text: String = Self.json) -> Slimming { Slimming.parse(Data(text.utf8)) }

    @Test func `should slim a type on the slim list`() {
        #expect(slimming().allows(Self.iPhone18))
    }

    @Test func `should keep full a type the slim list doesn't name`() {
        let iPad = Template(id: "T2", platform: .iOS, model: "iPad Air 11-inch (M3)", os: "iOS 18.6")
        let iOS27 = Template(id: "T3", platform: .iOS, model: "iPhone 17 Pro", os: "iOS 27.0")
        let pixel = Template(id: "P", platform: .android, model: "Simmer_API35", os: "Android 15")

        #expect(!slimming().allows(iPad))
        #expect(!slimming().allows(iOS27))
        #expect(!slimming().allows(pixel))
    }

    @Test func `should slim a tablet when the slim list names tablets`() {
        let list = slimming(#"""
        {"enabled": true, "tools": {"iOS": {"name": "simslim", "version": "0.19.1", "path": "/opt/simslim"}},
         "types": [{"platform": "iOS", "formFactor": "phone", "os": ["iOS 27."]},
                   {"platform": "iOS", "formFactor": "tablet", "os": ["iOS 18.", "iOS 26.", "iOS 27."]}]}
        """#)
        let iPadPro = Template(id: "T4", platform: .iOS, model: "iPad Pro 11-inch (M4)", os: "iOS 26.5")
        let iPhone27 = Template(id: "T5", platform: .iOS, model: "iPhone 17 Pro", os: "iOS 27.0")

        #expect(list.allows(iPadPro))
        #expect(list.allows(iPhone27))
        #expect(!list.allows(Self.iPhone18))
    }

    @Test func `should keep every type full when slimming is switched off`() {
        let off = slimming(Self.json.replacingOccurrences(of: "\"enabled\": true", with: "\"enabled\": false"))

        #expect(!off.allows(Self.iPhone18))
    }

    @Test func `should keep every type full when the settings are missing or unreadable`() {
        #expect(!Slimming.parse(Data()).allows(Self.iPhone18))
        #expect(!Slimming.parse(Data("{not json".utf8)).allows(Self.iPhone18))
        #expect(!Slimming.load(from: URL(fileURLWithPath: "/nonexistent/slim.json")).allows(Self.iPhone18))
    }

    @Test func `should keep a type full when its platform has no tool`() {
        let noTool = slimming(#"{"enabled": true, "tools": {}, "types": [{"platform": "iOS", "formFactor": "phone", "os": ["iOS 18."]}]}"#)

        #expect(!noTool.allows(Self.iPhone18))
    }

    @Test func `should name the tool a slim device of a platform was made with`() {
        #expect(slimming().tool(for: .iOS)?.label == "simslim@0.19.1")
        #expect(slimming().tool(for: .iOS)?.path == "/opt/simslim")
        #expect(slimming().tool(for: .iOS)?.profile == "/opt/simmer-ios.json")
        #expect(slimming().tool(for: .android) == nil)
    }

    @Test func `should list a template with the variant its new copies get`() {
        let slim = Template(id: "T1", platform: .iOS, model: "iPhone 16", os: "iOS 18.6", variant: .slim, slimTool: "simslim@0.19.1")

        #expect(slim.listing["variant"] as? String == "slim")
        #expect(slim.listing["slimTool"] as? String == "simslim@0.19.1")
        #expect(Self.iPhone18.listing["variant"] as? String == "full")
        #expect(Self.iPhone18.listing["slimTool"] is NSNull)
    }
}
