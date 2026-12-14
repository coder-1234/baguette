import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket

/// `GET /devices/:udid/crashes.json[?since=<epoch seconds>&process=<name>]`
///
/// A simulator app's crash lands on the Mac as an `.ips` report in the
/// user's DiagnosticReports folder; the report's `procPath` lives under
/// `CoreSimulator/Devices/<udid>/`, which ties it to one simulator. This
/// answers that simulator's newest reports, summarised (exception, reason,
/// crashed thread's top frames), so an agent sees why its app died without
/// reading the Mac's folder.
extension Server {

    static let crashReportLimit = 20
    static let crashFrameLimit = 15

    func registerCrashRoutes(
        on router: some RouterMethods<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/DiagnosticReports")
        for path in Self.deviceRoutes("crashes.json") {
            router.get(RouterPath(path)) { r, _ in
                if let rejected = rejectUntrustedBrowser(r) { return rejected }
                let since = r.uri.queryParameters.get("since").flatMap { Double(String($0)) }
                let process = r.uri.queryParameters.get("process").map { String($0) }
                let reports = Self.crashReports(in: folder, udid: Self.udidParam(r),
                                                since: since.map { Date(timeIntervalSince1970: $0) },
                                                process: process)
                let data = (try? JSONSerialization.data(withJSONObject: ["crashes": reports],
                                                        options: [.sortedKeys])) ?? Data(#"{"crashes":[]}"#.utf8)
                return Self.jsonResponse(String(decoding: data, as: UTF8.self))
            }
        }
    }

    /// Newest first, at most `crashReportLimit`, only reports from `udid`'s
    /// simulator, modified at or after `since`, and for `process` if given.
    static func crashReports(in folder: URL, udid: String, since: Date?, process: String?) -> [[String: Any]] {
        let marker = "/CoreSimulator/Devices/\(udid)/"
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.filter { $0.pathExtension == "ips" }.compactMap { url -> (URL, Date)? in
            guard let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return nil }
            if let since, date < since { return nil }
            return (url, date)
        }.sorted { $0.1 > $1.1 }
        var reports: [[String: Any]] = []
        for (url, date) in dated {
            guard reports.count < crashReportLimit,
                  let text = try? String(contentsOf: url, encoding: .utf8), text.contains(marker),
                  var report = crashSummary(text) else { continue }
            if let process, report["process"] as? String != process { continue }
            report["file"] = url.lastPathComponent
            report["modifiedAt"] = Int(date.timeIntervalSince1970)
            reports.append(report)
        }
        return reports
    }

    /// An `.ips` report is a one-line JSON header followed by a JSON body.
    static func crashSummary(_ text: String) -> [String: Any]? {
        guard let split = text.firstIndex(of: "\n"),
              let header = try? JSONSerialization.jsonObject(with: Data(text[..<split].utf8)) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: Data(text[split...].utf8)) as? [String: Any]
        else { return nil }
        var summary: [String: Any] = [:]
        summary["process"] = body["procName"] ?? header["app_name"] ?? header["name"]
        summary["bundleID"] = header["bundleID"] ?? (body["bundleInfo"] as? [String: Any])?["CFBundleIdentifier"]
        summary["version"] = header["app_version"]
        summary["timestamp"] = header["timestamp"]
        if let exception = body["exception"] as? [String: Any] {
            summary["exception"] = [exception["type"], exception["signal"]]
                .compactMap { $0 as? String }.joined(separator: " ")
        }
        if let termination = body["termination"] as? [String: Any] {
            summary["reason"] = termination["indicator"] ?? termination["reasons"]
        }
        if let asi = body["asi"] as? [String: [String]] {
            summary["messages"] = asi.values.flatMap { $0 }
        }
        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { $0["name"] as? String ?? "?" }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let faulting = body["faultingThread"] as? Int
        let crashed = threads.first { $0["triggered"] as? Bool == true }
            ?? faulting.flatMap { threads.indices.contains($0) ? threads[$0] : nil }
        let frames = (body["lastExceptionBacktrace"] as? [[String: Any]]).flatMap { $0.isEmpty ? nil : $0 }
            ?? crashed?["frames"] as? [[String: Any]] ?? []
        summary["frames"] = frames.prefix(crashFrameLimit).map { frame -> String in
            let index = frame["imageIndex"] as? Int ?? -1
            let image = images.indices.contains(index) ? images[index] : "?"
            return "\(image) \(frame["symbol"] as? String ?? "0x" + String(frame["imageOffset"] as? Int ?? 0, radix: 16))"
        }
        return summary.compactMapValues { $0 }
    }
}
