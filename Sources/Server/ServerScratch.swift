import Foundation

/// The temporary files a server stages while it serves: upload copies
/// (`baguette-upload-*`), plugin-run workspaces (`baguette-runs-*`) and
/// camera sources (`baguette-camera-source`). Each is reachable only
/// through the server that staged it, so whatever is still here when a
/// server starts was left by an earlier one that stopped mid-flight
/// (crash, kill, deploy) and nothing will ever reach it again.
struct ServerScratch {
    static let prefixes = ["baguette-runs-", "baguette-upload-", "baguette-camera-source"]

    let folder: URL

    init(folder: URL = FileManager.default.temporaryDirectory) {
        self.folder = folder
    }

    /// Removes every leftover. Call only before this server stages
    /// anything, and only when no other server shares the folder.
    func clear() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where Self.prefixes.contains(where: name.hasPrefix) {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
