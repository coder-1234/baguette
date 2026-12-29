import BaguetteDevice
import Foundation

/// Every kind of device baguette drives, listed once — the only place a kind
/// is named outside its own code. The CLI and `serve` both read it, so a new
/// kind is one line here.
///
/// Companion phones connect only while `serve` runs, so only it passes them.
/// This Mac's displays are reached only when asked for — they show, and
/// drive, the Mac itself.
public struct DeviceKinds: Sendable {
    public let simulators: any Simulators
    public var companions: (any Devices)?
    public var phones: any Devices
    public var androids: any Devices
    public var macs: (any Devices)?
    /// The device types this Mac makes fresh instances of.
    public var templates: any Templates
    /// Makes a device here a template or a fixed device.
    public var kindChanges: any KindChanges
    /// Makes or removes a template type's slim or full variant here.
    public var variantChanges: any VariantChanges
    private let androidTemplates = AndroidTemplates()

    /// Clears what instances that died unremoved left on disk. Only when
    /// serving starts: no copy is starting then, so none is mistaken for one.
    public func sweepLeftovers() { androidTemplates.sweep() }

    /// Every family but simulators has a default: phones on a cable through
    /// devicectl, live through `coreDevice` when the host links it
    /// (`phones: nil`), Android through adb (`androids: nil`), and neither
    /// companion phones nor this Mac's displays unless they are passed.
    public init(
        simulators: any Simulators,
        companions: (any Devices)? = nil,
        phones: (any Devices)? = nil,
        coreDevice: CoreDeviceAccess = .absent,
        androids: (any Devices)? = nil,
        macs: (any Devices)? = nil,
        templates: (any Templates)? = nil,
        kindChanges: (any KindChanges)? = nil,
        variantChanges: (any VariantChanges)? = nil
    ) {
        self.simulators = simulators
        self.companions = companions
        self.phones = phones ?? CoreDevicePhones(coreDevice: coreDevice)
        self.androids = androids ?? AndroidDevices()
        self.macs = macs
        self.templates = templates ?? CombinedTemplates([SimulatorTemplates(simulators: simulators), androidTemplates])
        self.kindChanges = kindChanges ?? CombinedKindChanges([SimulatorKindChanges(simulators: simulators), AndroidKindChanges()])
        self.variantChanges = variantChanges ?? CombinedVariantChanges([AndroidVariantChanges()])
    }

    /// Simulators, then companion phones, then phones on a cable, then
    /// Android emulators and phones, then this Mac's displays when asked for.
    public var devices: any Devices {
        CombinedDevices([SimulatorDevices(simulators)] + (companions.map { [$0] } ?? []) + [phones, androids] + (macs.map { [$0] } ?? []))
    }
}
