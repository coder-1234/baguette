import BaguetteDevice
import Foundation

/// The AVDs this Mac can copy: installed, and saved clean by setup with a
/// stamp still current. An instance is a read-only copy (`EmulatorCopies`).
final class AndroidTemplates: Templates, @unchecked Sendable {
    private let installedAVDs: @Sendable () -> [String]
    private let copies: EmulatorCopies?

    init(installedAVDs: @escaping @Sendable () -> [String] = {
             (AndroidTool.emulator.flatMap { try? $0.runAndWait(["-list-avds"]) })
                 .map { AVDListing.names(in: String(decoding: $0, as: UTF8.self)) } ?? []
         },
         copies: EmulatorCopies? = AndroidSDKLocation.emulator().map { EmulatorCopies(emulator: $0) }) {
        self.installedAVDs = installedAVDs
        self.copies = copies
    }

    /// Clears what copies that died unremoved left behind.
    func sweep() { copies?.sweep() }

    var all: [Template] {
        guard let copies else { return [] }
        return installedAVDs().filter(copies.isClean).map {
            Template(id: $0, platform: .android, model: $0, os: AVDImage.os(ofAVD: $0))
        }
    }

    /// Android copies are full until a slim snapshot is made for them.
    func create(from id: String, variant: Variant?) throws -> DeviceID {
        guard let copies, all.contains(where: { $0.id == id }) else { throw TemplateError.unknown(id: id) }
        return try copies.create(fromAVD: id)
    }
}
