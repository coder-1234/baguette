import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// Instances made from a template and removed again — the server's side,
/// with the templates and the device stood in for.
@Suite("InstanceRoutes")
struct InstanceRoutesTests {
    private static let pixel = Template(id: "Simmer_API36_Pixel9", platform: .android, model: "Simmer_API36_Pixel9", os: "Android 16")

    @Test func `should list every template this Mac can make instances of`() throws {
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])

        let json = try JSONSerialization.jsonObject(with: Data(Server.templatesJSON(templates).utf8)) as? [String: Any]

        let listed = json?["templates"] as? [[String: Any]]
        #expect(listed?.map { $0["id"] as? String } == ["Simmer_API36_Pixel9"])
        #expect(listed?.first?["platform"] as? String == "android")
        #expect(listed?.first?["os"] as? String == "Android 16")
    }

    @Test func `should make an instance of a template, naming it`() {
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])
        given(templates).create(from: .any).willReturn("Simmer_API36_Pixel9-5600")

        #expect(Server.createInstance(of: "Simmer_API36_Pixel9", templates: templates) == .created("Simmer_API36_Pixel9-5600"))
    }

    @Test func `should refuse an instance of a template this Mac doesn't have`() {
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])

        #expect(Server.createInstance(of: "Pixel_Unknown", templates: templates) == .unknownTemplate)
    }

    @Test func `should report a template that failed to make an instance, with what it said`() {
        struct Broke: Error, CustomStringConvertible { var description: String { "no free port" } }
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])
        given(templates).create(from: .any).willThrow(Broke())

        #expect(Server.createInstance(of: "Simmer_API36_Pixel9", templates: templates) == .failed("no free port"))
    }

    @Test func `should remove an instance`() {
        let removal = MockRemoval()
        given(removal).remove().willReturn()
        let host = routeDevices { $0.register(.removal) { removal } }

        #expect(Server.removeInstance(udid: "U", devices: host) == .ok)
        verify(removal).remove().called(1)
    }

    @Test func `should refuse to remove a device that isn't an instance, naming it`() {
        let host = routeDevices(name: "Simmer_API36_Pixel9")

        #expect(Server.removeInstance(udid: "U", devices: host)
            == .refused(.unable(ability: "removal", device: "Simmer_API36_Pixel9")))
    }

    @Test func `should refuse to remove a device it doesn't know`() {
        #expect(Server.removeInstance(udid: "nope", devices: routeDevices()) == .unknownDevice)
    }
}
