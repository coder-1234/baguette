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
    ///   202 `{"jobId": …}`   queued; starts once the device is free (off, no
    ///                        live copies) and nothing else changes here.
    ///                        The same change asked again answers the same job.
    ///   200 `{"status": "already"}`
    ///   409 `{"code": "CHANGING"|"LOW_DISK"|"IS_INSTANCE"|"NAME_TAKEN"|"IS_SLIM", "error": …}`
    ///   404 not a device here
    /// `GET /kind-jobs/:job`     `{"id", "device", "to", "state": pending|running|done|failed|cancelled|interrupted,
    ///                           "waiting"?, "error"?, "createdAt", "startedAt"?, "endedAt"?}`
    /// `DELETE /kind-jobs/:job`  cancel a pending change; 409 once it runs
    /// The listings mark a device with a change: `"kindChange": {"job", "to", "state", "waiting"?}`.
    func registerKindRoutes(
        on router: Router<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let jobs = kindJobs
        jobs.startTicking()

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
        /// an Android type's slim AVD made, or one of its AVDs removed, queued
        /// and polled like a kind change; the listings mark both AVDs
        /// `variantChange`. 409 codes add `IS_FIXED`, `LAST_VARIANT`, `NOT_SLIMMABLE`.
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

        router.delete("/kind-jobs/:job") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            return Self.cancelResponse(jobs.cancel(context.parameters.get("job") ?? ""))
        }
    }

    static func cancelResponse(_ cancel: KindJobs.Cancel) -> Response {
        switch cancel {
        case .cancelled: return okJSON
        case .unknown: return pluginError("unknown job", status: .notFound)
        case .running: return json(["ok": false, "code": "RUNNING", "error": "the change is running; it can't be cancelled"],
                                   status: .conflict)
        case .ended: return json(["ok": false, "code": "ENDED", "error": "the change has already ended"], status: .conflict)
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

    static func json(_ object: [String: Any], status: HTTPResponse.Status) -> Response {
        Response(status: status, headers: [.contentType: "application/json", .cacheControl: "no-cache"],
                 body: .init(byteBuffer: ByteBuffer(string: json(object))))
    }

    private static func json(_ object: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
}

