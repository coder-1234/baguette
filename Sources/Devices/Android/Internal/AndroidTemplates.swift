import BaguetteDevice
import Foundation

/// The AVDs this Mac can copy: installed, and saved clean by setup with a
/// stamp still current. An instance is a read-only copy (`EmulatorCopies`).
final class AndroidTemplates: Templates, @unchecked Sendable {
    private let installedAVDs: @Sendable () -> [String]
    private let copies: EmulatorCopies?
    private let slimming: Slimming
    private let os: @Sendable (String) -> String?
    private let facts: @Sendable (String) -> AVDFacts

    init(installedAVDs: @escaping @Sendable () -> [String] = {
             (AndroidTool.emulator.flatMap { try? $0.runAndWait(["-list-avds"]) })
                 .map { AVDListing.names(in: String(decoding: $0, as: UTF8.self)) } ?? []
         },
         copies: EmulatorCopies? = AndroidSDKLocation.emulator().map { EmulatorCopies(emulator: $0) },
         slimming: Slimming = .standard,
         os: @escaping @Sendable (String) -> String? = { AVDImage.os(ofAVD: $0) },
         facts: @escaping @Sendable (String) -> AVDFacts = { AVDFacts.read(AndroidSDKLocation.avdFolder(named: $0)) }) {
        self.installedAVDs = installedAVDs
        self.copies = copies
        self.slimming = slimming
        self.os = os
        self.facts = facts
    }

    /// Clears what copies that died unremoved left behind.
    func sweep() { copies?.sweep() }

    var all: [Template] {
        guard let copies else { return [] }
        let clean = installedAVDs().filter(copies.isClean)
        let names = Set(clean)
        return clean.map { avd in
            let base = SlimAVD.base(of: avd), os = os(avd)
            let hasSlim = names.contains(SlimAVD.slim(of: base)), hasFull = names.contains(base)
            let variants: [Variant] = (hasSlim ? [.slim] : []) + (hasFull ? [.full] : [])
            let slimByDefault = hasSlim && slimming.allows(Template(id: base, platform: .android, model: base, os: os))
            let facts = facts(avd)
            return Template(id: avd, platform: .android, model: avd, os: os,
                            variant: SlimAVD.isSlim(avd) ? .slim : .full, slimTool: slimming.tool(for: .android)?.label,
                            defaultVariant: SlimAVD.isSlim(avd) ? .slim : (slimByDefault ? .slim : .full),
                            variants: variants, baseType: base, diskBytes: facts.diskBytes, fingerprint: facts.fingerprint)
        }
    }

    /// Slim starts from the type's `_slim` AVD, full from the AVD itself. A
    /// type without a slim AVD makes full copies; a slim AVD whose full one
    /// is gone can't make a full copy.
    func create(from id: String, variant: Variant?) throws -> DeviceID {
        let all = all
        guard let copies, let template = all.first(where: { $0.id == id }) else { throw TemplateError.unknown(id: id) }
        let base = SlimAVD.base(of: id), slim = SlimAVD.slim(of: base)
        let has = { name in all.contains { $0.id == name } }
        switch variant ?? template.defaultVariant {
        case .slim: return try copies.create(fromAVD: has(slim) ? slim : base)
        case .full:
            guard has(base) else { throw TemplateError.variantUnavailable(id: id, variant: .full) }
            return try copies.create(fromAVD: base)
        }
    }
}
