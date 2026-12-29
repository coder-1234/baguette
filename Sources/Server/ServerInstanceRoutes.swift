import BaguetteDevice
import BaguetteDeviceFamilies
import Foundation
import HTTPTypes
import Hummingbird
import HummingbirdWebSocket
import NIOCore

/// Fresh instances of a device type, one per lease: made from a template
/// this Mac keeps, removed for good when the lease ends, so nothing one
/// user leaves reaches the next.
extension Server {

    /// `GET /templates.json`                 the types this Mac makes instances of
    /// `POST /templates/:id/instances`       make one (`{"variant": "slim"|"full"}`,
    ///                                       default the template's); answers
    ///                                       `{"id": …, "variant": "slim"|"full", "slimTool": …}`
    /// `DELETE /devices/:udid`               remove an instance, and what was
    ///                                       staged here for it
    func registerInstanceRoutes(
        on router: Router<BasicWebSocketRequestContext>,
        rejectUntrustedBrowser: @escaping @Sendable (Request) -> Response?
    ) {
        let devices = allDevices
        let templates = templates
        let inputs = inputs
        let motionSessions = motionSessions
        let kindJobs = kindJobs

        router.get("/templates.json") { _, _ in
            Self.jsonResponse(kindJobs.annotate(Self.templatesJSON(templates), list: "templates"))
        }

        router.post("/templates/:template/instances") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            let template = context.parameters.get("template") ?? ""
            if kindJobs.changing(template) {
                return Self.kindResponse(.refused(.changing, "\(template) is being changed; no copies meanwhile"))
            }
            let buffer = try? await r.body.collect(upTo: 64 * 1024)
            guard let variant = Self.requestedVariant(buffer.map { Data(buffer: $0) } ?? Data()) else {
                return Self.pluginError("variant must be \"slim\" or \"full\"", status: .badRequest)
            }
            switch Self.createInstance(of: template, variant: variant, templates: templates) {
            case .created(let id):
                await Self.forget(udid: id.raw, inputs: inputs, motion: motionSessions)
                let body = (try? JSONSerialization.data(withJSONObject: Self.createdJSON(id, devices: devices))) ?? Data()
                return Response(status: .created, headers: [.contentType: "application/json"],
                                body: .init(byteBuffer: ByteBuffer(bytes: body)))
            case .unknownTemplate: return Self.pluginError("unknown template: \(template)", status: .notFound)
            case .failed(let message): return Self.pluginError(message, status: .internalServerError)
            }
        }

        router.delete("/devices/:udid") { r, context in
            if let rejected = rejectUntrustedBrowser(r) { return rejected }
            let udid = context.parameters.get("udid") ?? ""
            switch Self.removeInstance(udid: udid, devices: devices) {
            case .ok:
                await Self.forget(udid: udid, inputs: inputs, motion: motionSessions)
                return Self.okJSON
            case .unknownDevice: return Self.pluginError("unknown udid: \(udid)", status: .notFound)
            case .refused(let refusal): return Self.refusal(refusal)
            case .failed(let message): return Self.pluginError(message, status: .internalServerError)
            }
        }
    }

    /// `{"id", "variant", "slimTool"}`: what the lease got, so an agent
    /// told nothing about variants still learns it is on a slim device.
    static func createdJSON(_ id: DeviceID, devices: any Devices) -> [String: Any] {
        // An emulator copy isn't listed until adb sees it: its slim AVD's name says.
        let described = (try? devices.find(id: id)) as? any VariantDescribed
        let slimCopy = described == nil && id.raw.range(of: "_slim-[0-9]+$", options: .regularExpression) != nil
        let variant = described?.variant ?? (slimCopy ? .slim : .full)
        let tool = described?.slimTool ?? (slimCopy ? Slimming.standard.tool(for: .android)?.label : nil)
        return ["id": id.raw, "variant": variant.rawValue, "slimTool": (variant == .slim ? tool : nil) ?? NSNull()]
    }

    enum InstanceOutcome: Equatable {
        case created(DeviceID)
        case unknownTemplate
        case failed(String)
    }

    static func templatesJSON(_ templates: any Templates) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["templates": templates.all.map(\.listing)],
                                               options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }

    /// The variant a lease asks for in `{"variant": "slim" | "full"}`:
    /// `.some(nil)` when it names none, nil when it names one we don't know.
    static func requestedVariant(_ body: Data) -> Variant?? {
        guard !body.isEmpty, let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let named = json["variant"] else { return .some(nil) }
        guard let raw = named as? String, let variant = Variant(rawValue: raw) else { return nil }
        return .some(variant)
    }

    static func createInstance(of template: String, variant: Variant? = nil, templates: any Templates) -> InstanceOutcome {
        guard templates.all.contains(where: { $0.id == template }) else { return .unknownTemplate }
        do { return .created(try templates.create(from: template, variant: variant)) }
        catch { return .failed(String(describing: error)) }
    }

    /// Drop what this server keeps under `udid`: instance ids come back
    /// (an Android copy's port), and the next copy must not inherit it.
    @MainActor
    static func forget(udid: String, staging: CameraSourceStaging = .shared,
                       inputs: DeviceInputs, motion: MotionSessions) async {
        await staging.clear(udid: udid)
        inputs.letGo(of: DeviceID(udid))
        motion.end(udid: udid)
    }

    static func removeInstance(udid: String, devices: any Devices) -> PowerOutcome {
        switch role(.removal, of: udid, in: devices) {
        case .unknownDevice: return .unknownDevice
        case .refused(let refusal): return .refused(refusal)
        case .role(let removal):
            do { try removal.remove(); return .ok }
            catch { return .failed(String(describing: error)) }
        }
    }
}
