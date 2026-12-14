import Foundation
import Testing
@testable import Baguette

/// A simulator app's crash reports, read from the Mac's DiagnosticReports
/// folder and tied to one simulator by the `procPath` in each report.
@Suite("Crash routes")
struct CrashRoutesTests {

    static let udid = "92BC06A2-B72B-49F4-9207-CD3FD6B93989"

    static func report(udid: String, process: String = "Demo") -> String {
        let header = #"{"app_name":"\#(process)","bundleID":"com.example.\#(process)","app_version":"1.0","timestamp":"2026-12-14 18:30:00.00 +0530","bug_type":"309"}"#
        let body = """
        {"procName":"\(process)","procPath":"/Users/u/Library/Developer/CoreSimulator/Devices/\(udid)/data/Containers/Bundle/Application/X/\(process).app/\(process)",
         "exception":{"type":"EXC_CRASH","signal":"SIGABRT"},"termination":{"indicator":"Abort trap: 6"},
         "asi":{"libswiftCore.dylib":["Fatal error: Unexpectedly found nil"]},"faultingThread":0,
         "usedImages":[{"name":"libsystem_kernel.dylib"},{"name":"\(process)"}],
         "threads":[{"triggered":true,"frames":[{"imageIndex":0,"symbol":"__pthread_kill"},{"imageIndex":1,"imageOffset":4096}]}]}
        """
        return header + "\n" + body
    }

    static func folder(_ files: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: url.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return url
    }

    @Test func `should summarise the exception, reason, messages and crashed frames`() throws {
        let summary = try #require(Server.crashSummary(Self.report(udid: Self.udid)))
        #expect(summary["process"] as? String == "Demo")
        #expect(summary["bundleID"] as? String == "com.example.Demo")
        #expect(summary["exception"] as? String == "EXC_CRASH SIGABRT")
        #expect(summary["reason"] as? String == "Abort trap: 6")
        #expect(summary["messages"] as? [String] == ["Fatal error: Unexpectedly found nil"])
        #expect(summary["frames"] as? [String] == ["libsystem_kernel.dylib __pthread_kill", "Demo 0x1000"])
    }

    @Test func `should list only this simulator's reports, filtered by process`() throws {
        let folder = try Self.folder([
            "Demo-1.ips": Self.report(udid: Self.udid),
            "Other-1.ips": Self.report(udid: Self.udid, process: "Other"),
            "Elsewhere-1.ips": Self.report(udid: "OTHER-UDID"),
            "notes.txt": Self.report(udid: Self.udid),
        ])
        let all = Server.crashReports(in: folder, udid: Self.udid, since: nil, process: nil)
        #expect(Set(all.compactMap { $0["file"] as? String }) == ["Demo-1.ips", "Other-1.ips"])
        let demo = Server.crashReports(in: folder, udid: Self.udid, since: nil, process: "Demo")
        #expect(demo.map { $0["file"] as? String } == ["Demo-1.ips"])
        #expect(Server.crashReports(in: folder, udid: Self.udid, since: Date().addingTimeInterval(60), process: nil).isEmpty)
    }

    @Test func `should ignore reports that are not ips JSON`() {
        #expect(Server.crashSummary("not json") == nil)
    }

    @Test func `should answer under the devices tree and a simulator's old one`() {
        #expect(Server.deviceRoutes("crashes.json") == ["/devices/:udid/crashes.json", "/simulators/:udid/crashes.json"])
    }
}
