import BaguetteDevice
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import NIOCore

/// Making a device on this Mac a template or a fixed device, as `setup.sh
/// make-template` / `make-fixed` do, for a pool's admin.
extension Server {

    /// `POST /devices/:id/kind` `{"to": "template"|"fixed"}`
    ///   202 `{"jobId": …}`   checked and started; poll the job
    ///   200 `{"status": "already"}`
    ///   409 `{"code": "BOOTED"|"LIVE_COPIES"|"LOW_DISK"|"IS_INSTANCE"|"NAME_TAKEN"|"BUSY", "error": …}`
    ///   404 not a device here
    /// `GET /kind-jobs/:job`  `{"id", "device", "to", "state": running|done|failed, "error"?, "startedAt", "endedAt"?}`
    func registerKindRoutes(
        on router: Router<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let jobs = kindJobs

        router.post("/devices/:udid/kind") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            let id = context.parameters.get("udid") ?? ""
            let buffer = try? await r.body.collect(upTo: 4 * 1024)
            let body = buffer.map { Data(String(buffer: $0).utf8) } ?? Data()
            guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let to = (object["to"] as? String).flatMap(DeviceKindTarget.init(rawValue:)) else {
                return Self.pluginError("body must be {\"to\": \"template\" or \"fixed\"}", status: .badRequest)
            }
            return Self.kindResponse(jobs.start(id, to: to))
        }

        /// `POST /devices/:id/variant` `{"make": "slim"}` | `{"remove": "slim"|"full"}`:
        /// an Android type's slim AVD made, or one of its AVDs removed, as a
        /// job polled like a kind change. 409 codes add `IS_SLIM`, `IS_FIXED`,
        /// `LAST_VARIANT`, `NOT_SLIMMABLE`.
        router.post("/devices/:udid/variant") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            let id = context.parameters.get("udid") ?? ""
            let buffer = try? await r.body.collect(upTo: 4 * 1024)
            guard let action = VariantAction.parse(buffer.map { Data(String(buffer: $0).utf8) } ?? Data()) else {
                return Self.pluginError("body must be {\"make\": \"slim\"} or {\"remove\": \"slim\" or \"full\"}",
                                        status: .badRequest)
            }
            return Self.kindResponse(jobs.start(id, variant: action))
        }

        router.get("/kind-jobs/:job") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            guard let job = jobs.job(context.parameters.get("job") ?? "") else {
                return Self.pluginError("unknown job", status: .notFound)
            }
            return Self.jsonResponse(Self.json(job.listing))
        }
    }

    static func kindResponse(_ start: KindJobs.Start) -> Response {
        switch start {
        case .started(let id): return json(["jobId": id], status: .accepted)
        case .already: return json(["status": "already"], status: .ok)
        case .unknown: return json(["ok": false, "code": "NOT_FOUND", "error": "no such device on this Mac"], status: .notFound)
        case .refused(let code, let message):
            return json(["ok": false, "code": code.rawValue, "error": message], status: .conflict)
        }
    }

    private static func json(_ object: [String: Any], status: HTTPResponse.Status) -> Response {
        Response(status: status, headers: [.contentType: "application/json", .cacheControl: "no-cache"],
                 body: .init(byteBuffer: ByteBuffer(string: json(object))))
    }

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
}

/// The kind changes this server ran: one at a time per Mac, each on a thread
/// of its own (an Android snapshot takes minutes), kept for an hour after it
/// ends. Each change that succeeds is appended to the Mac's change log, the
/// one `setup.sh` writes (`~/simmer-variety/changes.log`).
final class KindJobs: @unchecked Sendable {
    enum State: String { case running, done, failed }

    struct Job {
        let id: String
        let device: String
        /// `template`, `fixed`, `make slim`, `remove full`, …
        let to: String
        var state: State
        var error: String?
        let startedAt: Date
        var endedAt: Date?

        var listing: [String: Any] {
            var result: [String: Any] = ["id": id, "device": device, "to": to, "state": state.rawValue,
                                         "startedAt": Int(startedAt.timeIntervalSince1970 * 1000)]
            if let error { result["error"] = error }
            if let endedAt { result["endedAt"] = Int(endedAt.timeIntervalSince1970 * 1000) }
            return result
        }
    }

    enum Start: Equatable {
        case started(String)
        case already
        case unknown
        case refused(KindRefusal, String)
    }

    private let changes: any KindChanges
    private let variants: any VariantChanges
    private let log: URL
    private let run: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var jobs: [String: Job] = [:]

    init(changes: any KindChanges,
         variants: any VariantChanges = CombinedVariantChanges([]),
         log: URL = KindJobs.defaultLog(),
         run: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in Thread.detachNewThread(work) },
         now: @escaping @Sendable () -> Date = Date.init) {
        self.changes = changes
        self.variants = variants
        self.log = log
        self.run = run
        self.now = now
    }

    static func defaultLog(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["BAGUETTE_CHANGE_LOG"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("simmer-variety/changes.log")
    }

    func job(_ id: String) -> Job? { lock.withLock { jobs[id] } }

    func start(_ device: String, to target: DeviceKindTarget) -> Start {
        start(device, action: target.rawValue) { changes.plan(device, to: target) }
    }

    func start(_ device: String, variant action: VariantAction) -> Start {
        start(device, action: action.label) { variants.plan(device, action) }
    }

    private func start(_ device: String, action: String, planned: () -> KindPlanOutcome) -> Start {
        lock.lock()
        let cutoff = now().addingTimeInterval(-3600)
        jobs = jobs.filter { $0.value.endedAt.map { $0 > cutoff } ?? true }
        if jobs.values.contains(where: { $0.state == .running }) {
            lock.unlock()
            return .refused(.busy, "another kind change is running on this Mac")
        }
        let plan: KindChangePlan
        switch planned() {
        case .already: lock.unlock(); return .already
        case .unknown: lock.unlock(); return .unknown
        case .refused(let code, let message): lock.unlock(); return .refused(code, message)
        case .plan(let p): plan = p
        }
        let id = UUID().uuidString.lowercased()
        jobs[id] = Job(id: id, device: device, to: action, state: .running, error: nil, startedAt: now(), endedAt: nil)
        lock.unlock()
        run { [self] in
            do {
                let line = try plan.run()
                record(line, scope: plan.scope)
                finish(id, .done, nil)
            } catch {
                finish(id, .failed, String(describing: error))
            }
        }
        return .started(id)
    }

    private func finish(_ id: String, _ state: State, _ error: String?) {
        lock.withLock {
            jobs[id]?.state = state
            jobs[id]?.error = error
            jobs[id]?.endedAt = now()
        }
    }

    /// `<time> <line> src=baguette scope=<scope>`: setup's format, so
    /// `setup.sh variety-revert` and a reader of the log see one history.
    private func record(_ line: String, scope: String) {
        let stamp = ISO8601DateFormatter().string(from: now())
        let entry = "\(stamp) \(line) src=baguette scope=\(scope)\n"
        let fm = FileManager.default
        try? fm.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: log.path) { fm.createFile(atPath: log.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: log) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(entry.utf8))
    }
}
