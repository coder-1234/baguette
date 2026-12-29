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

    public init(id: String, platform: DeviceKind.Platform, model: String, os: String?) {
        self.id = id
        self.platform = platform
        self.model = model
        self.os = os
    }

    public var listing: [String: Any] {
        var result: [String: Any] = ["id": id, "platform": platform.rawValue, "model": model]
        if let os { result["os"] = os }
        if let formFactor = FormFactor.of(model, id) { result["formFactor"] = formFactor.rawValue }
        return result
    }
}

/// One family's templates, and the instances made of them.
@Mockable
public protocol Templates: Sendable {
    var all: [Template] { get }
    /// Starts a new instance of the template `id` names and answers its id.
    func create(from id: String) throws -> DeviceID
}

public enum TemplateError: Error, Equatable, CustomStringConvertible {
    case unknown(id: String)

    public var description: String {
        switch self {
        case .unknown(let id): "no template \(id) on this Mac"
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

    public func create(from id: String) throws -> DeviceID {
        guard let source = sources.first(where: { $0.all.contains { $0.id == id } }) else {
            throw TemplateError.unknown(id: id)
        }
        return try source.create(from: id)
    }
}
