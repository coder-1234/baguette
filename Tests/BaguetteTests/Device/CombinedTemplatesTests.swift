import Foundation
import Testing
@testable import BaguetteDevice

/// Every family's templates, merged into the one list the server reads.
@Suite("CombinedTemplates")
struct CombinedTemplatesTests {
    private final class Fixed: Templates, @unchecked Sendable {
        let all: [Template]
        var made: [String] = []
        init(_ all: [Template]) { self.all = all }
        func create(from id: String) throws -> DeviceID { made.append(id); return DeviceID("\(id)-copy") }
    }

    @Test func `should list every family's templates`() {
        let android = Fixed([Template(id: "Pixel", platform: .android, model: "Pixel", os: nil)])
        let ios = Fixed([Template(id: "T1", platform: .iOS, model: "iPhone 17 Pro", os: "iOS 27.1")])

        #expect(CombinedTemplates([android, ios]).all.map(\.id) == ["Pixel", "T1"])
    }

    @Test func `should make an instance through the family whose template it is`() throws {
        let android = Fixed([Template(id: "Pixel", platform: .android, model: "Pixel", os: nil)])
        let ios = Fixed([Template(id: "T1", platform: .iOS, model: "iPhone 17 Pro", os: nil)])

        #expect(try CombinedTemplates([android, ios]).create(from: "T1") == "T1-copy")
        #expect(ios.made == ["T1"])
        #expect(android.made.isEmpty)
    }

    @Test func `should refuse an instance of a template no family has`() {
        #expect(throws: TemplateError.unknown(id: "nope")) { try CombinedTemplates([]).create(from: "nope") }
    }
}
