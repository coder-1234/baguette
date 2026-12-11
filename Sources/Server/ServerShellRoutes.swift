import BaguetteDevice
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import NIOCore

/// `POST /devices/:udid/shell` — the stream socket's `shell` message for a
/// caller without a socket. Body: `{"cmd":[…] | "…", "id"?}`. Trusted
/// browsers only; no plugin capability names it.
extension Server {

    enum ShellRouteOutcome: Equatable {
        case ran(ShellDispatch.Outcome)
        case unknownDevice
        case refused(DeviceError)
    }

    func registerShellRoutes(
        on router: some RouterMethods<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let devices = allDevices
        for path in Self.deviceRoutes("shell") {
            router.post(RouterPath(path)) { r, _ in
                if let rejected = rejectUntrustedBrowser(r) { return rejected }
                let buffer = try? await r.body.collect(upTo: 64 * 1024)
                let body = buffer.map { String(buffer: $0) } ?? ""
                switch await Self.shell(udid: Self.udidParam(r), body: body, devices: devices) {
                case .unknownDevice:
                    return Self.pluginError("unknown udid: \(Self.udidParam(r))", status: .notFound)
                case .refused(let refusal):
                    return Self.refusal(refusal)
                case .ran(let outcome):
                    let status: HTTPResponse.Status
                    switch outcome {
                    case .ran: status = .ok
                    case .refused, .notShell: status = .forbidden
                    case .failed: status = .internalServerError
                    }
                    return Response(
                        status: status,
                        headers: [.contentType: "application/json", .cacheControl: "no-cache"],
                        body: .init(byteBuffer: ByteBuffer(string: outcome.resultFrame
                            ?? #"{"type":"shell_result","ok":false,"error":"no cmd"}"#)))
                }
            }
        }
    }

    static func shell(udid: String, body: String, devices: any Devices) async -> ShellRouteOutcome {
        let shell: any Shell
        switch role(.shell, of: udid, in: devices) {
        case .unknownDevice: return .unknownDevice
        case .refused(let refusal): return .refused(refusal)
        case .role(let role): shell = role
        }
        var line = body
        if let data = body.data(using: .utf8),
           var dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict["type"] = "shell"
            if let encoded = try? JSONSerialization.data(withJSONObject: dict) {
                line = String(decoding: encoded, as: UTF8.self)
            }
        }
        let outcome = await ShellDispatch.dispatch(line: line, shell: shell)
        return .ran(outcome == .notShell ? .refused("body must be {\"cmd\":…}", id: nil) : outcome)
    }
}
