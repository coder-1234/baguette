import Foundation
import Mockable

/// An instance made from a template, removed for good: stopped, and every
/// file it wrote deleted. Only instances register it; a template or a
/// device of its own can't be removed this way.
@Mockable
public protocol Removal: Sendable {
    func remove() throws
}

public extension Ability where Role == any Removal {
    static var removal: Self { .init(name: "removal") }
}
