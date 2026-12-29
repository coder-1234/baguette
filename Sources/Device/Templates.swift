import Foundation
import Mockable

/// A device type this Mac can make fresh instances of — an AVD saved clean,
/// a simulator booted once and kept off. Never leased or booted itself:
/// every lease gets a new instance, removed when it ends, so nothing one
/// user leaves reaches the next.
public struct Template: Equatable, Sendable {
    public let id: String
    public let platform: DeviceKind.Platform
    public let model: String
    public let os: String?
    /// iOS: what a new copy comes up as when the lease doesn't say. Android:
    /// what this AVD itself is — a `<name>_slim` AVD is slim.
    public let variant: Variant
    /// The tool a slim copy is made with (`simslim@0.19.1`); nil when full.
    public let slimTool: String?
    /// What a new copy comes up as when the lease doesn't say.
    public let defaultVariant: Variant
    /// The variants a lease can ask this template for.
    public let variants: [Variant]
    /// Android: the full AVD's name, the same for a type's slim and full AVD.
    public let baseType: String?
    /// Android: the AVD's size on disk.
    public let diskBytes: Int64?
    /// Android: the system image, the Play services version and a hash of
    /// the installed apps, as setup saved them.
    public let fingerprint: [String: String]?

    public init(id: String, platform: DeviceKind.Platform, model: String, os: String?,
                variant: Variant = .full, slimTool: String? = nil, defaultVariant: Variant? = nil,
                variants: [Variant]? = nil, baseType: String? = nil, diskBytes: Int64? = nil,
                fingerprint: [String: String]? = nil) {
        self.id = id
        self.platform = platform
        self.model = model
        self.os = os
        self.variant = variant
        self.slimTool = variant == .slim ? slimTool : nil
        self.defaultVariant = defaultVariant ?? variant
        self.variants = variants ?? (variant == .slim ? [.slim, .full] : [.full])
        self.baseType = baseType
        self.diskBytes = diskBytes
        self.fingerprint = fingerprint
    }

    public var listing: [String: Any] {
        var result: [String: Any] = ["id": id, "platform": platform.rawValue, "model": model]
        if let os { result["os"] = os }
        if let formFactor = FormFactor.of(model, id) { result["formFactor"] = formFactor.rawValue }
        result["variant"] = variant.rawValue
        result["slimTool"] = slimTool ?? NSNull()
        result["defaultVariant"] = defaultVariant.rawValue
        result["variants"] = variants.map(\.rawValue)
        result["kind"] = "template"
        if let baseType { result["baseType"] = baseType }
        if let diskBytes { result["diskBytes"] = diskBytes }
        if let fingerprint { result["fingerprint"] = fingerprint }
        return result
    }
}

/// One family's templates, and the instances made of them.
@Mockable
public protocol Templates: Sendable {
    var all: [Template] { get }
    /// Starts a new instance of the template `id` names and answers its id.
    /// `variant` nil takes the template's own; a slim copy that can't be
    /// slimmed comes up full, a full one that can't be made is an error.
    func create(from id: String, variant: Variant?) throws -> DeviceID
}

public extension Templates {
    func create(from id: String) throws -> DeviceID { try create(from: id, variant: nil) }
}

public enum TemplateError: Error, Equatable, CustomStringConvertible {
    case unknown(id: String)
    case variantUnavailable(id: String, variant: Variant)

    public var description: String {
        switch self {
        case .unknown(let id): "no template \(id) on this Mac"
        case .variantUnavailable(let id, let variant): "template \(id) can't make a \(variant.rawValue) copy on this Mac"
        }
    }
}

/// Every family's templates; an instance is made by the family whose it is.
public final class CombinedTemplates: Templates, @unchecked Sendable {
    private let sources: [any Templates]

    public init(_ sources: [any Templates]) {
        self.sources = sources
    }

    public var all: [Template] { sources.flatMap(\.all) }

    public func create(from id: String, variant: Variant?) throws -> DeviceID {
        guard let source = sources.first(where: { $0.all.contains { $0.id == id } }) else {
            throw TemplateError.unknown(id: id)
        }
        return try source.create(from: id, variant: variant)
    }
}
