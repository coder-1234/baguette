import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// Instances made from a template and removed again — the server's side,
/// with the templates and the device stood in for.
private final class Made: @unchecked Sendable {
    private let lock = NSLock()
    private var made = 0
    var count: Int { lock.withLock { made } }
    func add() { lock.withLock { made += 1 } }
}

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
        #expect(listed?.first?["formFactor"] as? String == "phone")
    }

    @Test func `should make an instance of a template, naming it`() {
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])
        given(templates).create(from: .any, variant: .any).willReturn("Simmer_API36_Pixel9-5600")

        #expect(Server.createInstance(of: "Simmer_API36_Pixel9", templates: templates) == .created("Simmer_API36_Pixel9-5600"))
    }

    @Test func `should make an instance of the variant the lease asks for`() {
        let templates = MockTemplates()
        given(templates).all.willReturn([Self.pixel])
        given(templates).create(from: .any, variant: .value(.full)).willReturn("Simmer_API36_Pixel9-5600")

        #expect(Server.createInstance(of: "Simmer_API36_Pixel9", variant: .full, templates: templates) == .created("Simmer_API36_Pixel9-5600"))
    }

    @Test func `should read the variant a lease asks for from its body, and none when it names none`() {
        #expect(Server.requestedVariant(Data(#"{"variant":"full"}"#.utf8)) == .some(.full))
        #expect(Server.requestedVariant(Data(#"{"variant":"slim"}"#.utf8)) == .some(.slim))
        #expect(Server.requestedVariant(Data()) == .some(nil))
        #expect(Server.requestedVariant(Data("{}".utf8)) == .some(nil))
    }

    @Test func `should answer a new instance's id with the variant it came up as, full when it can't tell`() {
        let devices = MockDevices()
        given(devices).find(id: .any).willReturn(nil)

        let body = Server.createdJSON("Simmer_API35-5600", devices: devices)

        #expect(body["id"] as? String == "Simmer_API35-5600")
        #expect(body["variant"] as? String == "full")
        #expect(body["slimTool"] is NSNull)
        #expect(Server.createdJSON("Simmer_API35_slim-5602", devices: devices)["variant"] as? String == "slim")
    }

    @Test func `should refuse a variant it doesn't know`() {
        #expect(Server.requestedVariant(Data(#"{"variant":"tiny"}"#.utf8)) == nil)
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
        given(templates).create(from: .any, variant: .any).willThrow(Broke())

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

    @Test @MainActor func `should forget everything kept for an instance's id, so the next copy under it starts clean`() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let staging = CameraSourceStaging(root: root)
        try await staging.stage(udid: "Pixel-5600", filename: "a.mp4", data: Data([1]))
        try await staging.stage(udid: "Other-5602", filename: "a.mp4", data: Data([1]))
        let motion = MotionSessions()
        _ = motion.session(for: "Pixel-5600") { MockMotion() }
        let made = Made()
        let host = routeDevices("Pixel-5600") { $0.register(.touch) { made.add(); return MockTouch() } }
        let inputs = DeviceInputs()
        let device = try #require(try host.find(id: "Pixel-5600"))
        _ = try inputs.input(of: device)

        await Server.forget(udid: "Pixel-5600", staging: staging, inputs: inputs, motion: motion)

        #expect(staging.path(udid: "Pixel-5600") == nil)
        #expect(staging.path(udid: "Other-5602") != nil)
        #expect(motion.active(udid: "Pixel-5600") == nil)
        _ = try inputs.input(of: device)
        #expect(made.count == 2)
    }

    @Test @MainActor func `should forget what was kept for a device once it is erased`() async throws {
        let motion = MotionSessions()
        _ = motion.session(for: "U") { MockMotion() }
        let power = MockPower()
        given(power).erase().willReturn()
        let host = routeDevices("U") { $0.register(.power) { power } }

        let outcome = await Server.erase(udid: "U", devices: host, inputs: DeviceInputs(), motion: motion)

        #expect(outcome == .ok)
        #expect(motion.active(udid: "U") == nil)
    }

    @Test func `should refuse to remove a device it doesn't know`() {
        #expect(Server.removeInstance(udid: "nope", devices: routeDevices()) == .unknownDevice)
    }
}
