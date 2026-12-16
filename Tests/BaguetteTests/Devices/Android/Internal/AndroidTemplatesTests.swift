import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// The AVDs a Mac can copy: those setup saved clean and still current.
@Suite("AndroidTemplates")
struct AndroidTemplatesTests {
    @Test func `should offer only the AVDs with a current clean snapshot as templates`() {
        let templates = AndroidTemplates(installedAVDs: { ["Simmer_API36_Pixel9", "Simmer_API35"] },
                                         copies: EmulatorCopies(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                                                isClean: { $0 == "Simmer_API36_Pixel9" }))

        #expect(templates.all.map(\.id) == ["Simmer_API36_Pixel9"])
        #expect(templates.all.first?.platform == .android)
    }

    @Test func `should refuse an instance of an AVD that isn't a template`() {
        let templates = AndroidTemplates(installedAVDs: { ["Simmer_API35"] },
                                         copies: EmulatorCopies(emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                                                isClean: { _ in false }))

        #expect(throws: TemplateError.unknown(id: "Simmer_API35")) { try templates.create(from: "Simmer_API35") }
    }
}
