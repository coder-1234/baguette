import BaguetteDevice
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import NIOCore

/// `GET` / `PUT /devices/:udid/file?path=…` — a file on the device, carried
/// as its bytes: what a shell command left there (a recording, a heap dump)
/// out, what one will need in. Trusted browsers only; no plugin capability
/// names it.
extension Server {

    enum FileRouteOutcome: Equatable {
        case read(Data)
        case written(Int)
        case failed(FilesError)
        case noPath
        case unknownDevice
        case refused(DeviceError)
    }

    func registerDeviceFileRoutes(
        on router: some RouterMethods<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let devices = allDevices
        for path in Self.deviceRoutes("file") {
            router.get(RouterPath(path)) { r, _ in
                if let rejected = rejectUntrustedBrowser(r) { return rejected }
                let outcome = await Self.readFile(udid: Self.udidParam(r), path: Self.fileParam(r), devices: devices)
                return Self.response(outcome, udid: Self.udidParam(r))
            }
            router.put(RouterPath(path)) { r, _ in
                if let rejected = rejectUntrustedBrowser(r) { return rejected }
                guard let buffer = try? await r.body.collect(upTo: mostFileBytes) else {
                    return Self.response(.failed(.tooLarge(mostFileBytes)), udid: Self.udidParam(r))
                }
                let outcome = await Self.writeFile(udid: Self.udidParam(r), path: Self.fileParam(r),
                                                   data: Data(buffer.readableBytesView), devices: devices)
                return Self.response(outcome, udid: Self.udidParam(r))
            }
        }
    }

    private static func fileParam(_ r: Request) -> String {
        r.uri.queryParameters.get("path").map { String($0) } ?? ""
    }

    private static func response(_ outcome: FileRouteOutcome, udid: String) -> Response {
        switch outcome {
        case .read(let data):
            return Response(status: .ok,
                            headers: [.contentType: "application/octet-stream", .cacheControl: "no-cache"],
                            body: .init(byteBuffer: ByteBuffer(data: data)))
        case .written(let bytes):
            return Response(status: .ok, headers: [.contentType: "application/json"],
                            body: .init(byteBuffer: ByteBuffer(string: #"{"ok":true,"bytes":\#(bytes)}"#)))
        case .failed(let error):
            let status: HTTPResponse.Status = switch error {
            case .outside: .forbidden
            case .tooLarge: .contentTooLarge
            case .failed: .notFound
            }
            return pluginError(String(describing: error), status: status)
        case .noPath: return pluginError("path query parameter required", status: .badRequest)
        case .unknownDevice: return pluginError("unknown udid: \(udid)", status: .notFound)
        case .refused(let why): return Self.refusal(why)
        }
    }

    static func readFile(udid: String, path: String, devices: any Devices) async -> FileRouteOutcome {
        await withFiles(udid: udid, path: path, devices: devices) { .read(try await $0.read(path)) }
    }

    static func writeFile(udid: String, path: String, data: Data, devices: any Devices) async -> FileRouteOutcome {
        await withFiles(udid: udid, path: path, devices: devices) {
            try await $0.write(data, to: path)
            return .written(data.count)
        }
    }

    private static func withFiles(
        udid: String, path: String, devices: any Devices,
        _ act: (any Files) async throws -> FileRouteOutcome
    ) async -> FileRouteOutcome {
        let files: any Files
        switch role(.files, of: udid, in: devices) {
        case .unknownDevice: return .unknownDevice
        case .refused(let refusal): return .refused(refusal)
        case .role(let role): files = role
        }
        guard !path.isEmpty else { return .noPath }
        do { return try await act(files) } catch let error as FilesError {
            return .failed(error)
        } catch {
            return .failed(.failed(String(describing: error)))
        }
    }
}
