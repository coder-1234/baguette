import Foundation

/// Whether a simulator came up slim, read from the launch settings
/// (`disabled.plist`) launchd_sim keeps for it under the shared temporary
/// folder, the file simslim writes. Read, never assumed: a copy whose
/// slimming failed has none, and lists as full.
struct SlimMarks: Sendable {
    static let standardRoot = URL(fileURLWithPath: "/private/var/tmp")
    /// A slim profile switches well over a hundred services off; a stock
    /// simulator may carry a few entries of its own.
    static let slimFloor = 50

    let root: URL

    init(root: URL = SlimMarks.standardRoot) { self.root = root }

    func folder(udid: String) -> URL { root.appendingPathComponent("com.apple.CoreSimulator.SimDevice.\(udid)") }

    func isSlim(udid: String) -> Bool {
        guard let data = try? Data(contentsOf: folder(udid: udid).appendingPathComponent("disabled.plist")),
              let entries = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
        else { return false }
        return entries.values.filter { ($0 as? Bool) == true }.count >= Self.slimFloor
    }
}
