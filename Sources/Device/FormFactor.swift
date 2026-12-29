import Foundation

/// Phone or tablet, guessed from a device's model or name, so a host can
/// charge a tablet's larger memory. Nil when the name says neither; callers
/// treat that as a tablet.
public enum FormFactor: String, Sendable {
    case phone
    case tablet

    private static let tablets = ["ipad", "tablet", "pixel_c", "pixel c", "nexus_9", "nexus 9", "nexus_10", "nexus 10"]
    private static let phones = ["iphone", "pixel", "nexus", "phone", "galaxy_s", "galaxy s"]

    public static func of(_ names: String?...) -> FormFactor? {
        let text = names.compactMap { $0?.lowercased() }.joined(separator: " ")
        if tablets.contains(where: text.contains) { return .tablet }
        if phones.contains(where: text.contains) { return .phone }
        return nil
    }
}
