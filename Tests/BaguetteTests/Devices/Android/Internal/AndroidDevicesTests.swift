import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// The Android family as a source of `Devices`: what adb lists, with adb's
/// child process stood in for.
@Suite("AndroidDevices")
struct AndroidDevicesTests {
    private static let adbPath = URL(fileURLWithPath: "/opt/homebrew/bin/adb")
    private static let listing = Data("""
        List of devices attached
        emulator-5554          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a transport_id:1
        37201FDJH004VE         device usb:1-1 product:panther model:Pixel_7 device:panther transport_id:3

        """.utf8)

    private static let pixel = RunningEmulator(serial: "emulator-5554", avd: "baguette_pixel", port: 8554, token: "tok")

    private func devices(_ fake: FakeDevicectl, running: [RunningEmulator] = [],
                         installed: [String] = [], booted: Bool = true) -> AndroidDevices {
        let asked = fake.outputFor
        fake.outputFor = { arguments in
            arguments.suffix(2) == ["getprop", "sys.boot_completed"]
                ? Data((booted ? "1\n" : "\n").utf8) : asked?(arguments)
        }
        return AndroidDevices(adb: AndroidTool(executable: Self.adbPath, makeSubprocess: fake.make),
                       emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                       runningEmulators: { running }, installedAVDs: { installed })
    }

    @Test func `should list the Android devices adb is attached to, leaving out an emulator whose AVD is not known yet`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake).all

        // Its AVD names it moments later; listed now, it would be a second,
        // nameless device ("sdk gphone64 arm64") that outlives the boot.
        #expect(all.map(\.id) == ["37201FDJH004VE"])
        #expect(all.map(\.name) == ["Pixel 7"])
        #expect(all.map(\.kind) == [DeviceKind(platform: .android, reality: .physical, model: "Pixel_7")])
        #expect(all.map(\.state) == [.ready])
    }

    @Test func `should name each copy of one AVD by its port, keeping the AVD listed as off, when copies run`() {
        let fake = FakeDevicectl()
        fake.output = Data("""
            List of devices attached
            emulator-5600          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a transport_id:1
            emulator-5602          device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a transport_id:2

            """.utf8)
        let copies = [RunningEmulator(serial: "emulator-5600", avd: "Simmer_API36_Pixel9", port: 8600, token: "a"),
                      RunningEmulator(serial: "emulator-5602", avd: "Simmer_API36_Pixel9", port: 8602, token: "b")]

        let all = devices(fake, running: copies, installed: ["Simmer_API36_Pixel9"]).all

        #expect(all.map(\.id) == ["Simmer_API36_Pixel9-5600", "Simmer_API36_Pixel9-5602", "Simmer_API36_Pixel9"])
        #expect(all.map(\.state) == [.ready, .ready, .off])
        #expect(all.map { $0.abilities.names.contains("removal") } == [true, true, false])
    }

    @Test func `should list an emulator whose AVD is not known yet once its console names it`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing
        fake.outputFor = { $0.suffix(3) == ["emu", "avd", "name"] ? Data("Simmer_API36_Pixel9\nOK\n".utf8) : nil }

        #expect(devices(fake).all.map(\.id) == ["Simmer_API36_Pixel9", "37201FDJH004VE"])
    }

    @Test func `should keep an unnamed emulator's AVD listed as off, as one device`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake, installed: ["Simmer_API36_Pixel9"]).all

        #expect(all.map(\.id) == ["37201FDJH004VE", "Simmer_API36_Pixel9"])
        #expect(all.last?.state == .off)
    }

    @Test func `should list an emulator adb sees as starting until Android has finished booting`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake, running: [Self.pixel], booted: false).all

        #expect(all.map(\.id) == ["baguette_pixel", "37201FDJH004VE"])
        #expect(all.map(\.state) == [.starting, .ready])
    }

    @Test func `should name a running emulator by its AVD, listed once, when its discovery file is missing`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing
        fake.outputFor = { $0.contains("emu") ? Data("baguette_pixel\r\nOK\r\n".utf8) : nil }

        let all = devices(fake, installed: ["baguette_pixel", "Pixel_9"]).all

        #expect(all.map(\.id) == ["baguette_pixel", "37201FDJH004VE", "Pixel_9"])
        #expect(all.first?.state == .ready)
    }

    @Test func `should find an Android device by its serial`() throws {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        #expect(try devices(fake).find(id: "37201FDJH004VE")?.name == "Pixel 7")
        #expect(try devices(fake).find(id: "nobody") == nil)
    }

    @Test func `should answer a lookup from its last listing while it is fresh, without running adb again`() throws {
        let fake = FakeDevicectl()
        fake.output = Self.listing
        let android = AndroidDevices(adb: AndroidTool(executable: Self.adbPath, makeSubprocess: fake.make),
                                     emulator: URL(fileURLWithPath: "/sdk/emulator/emulator"),
                                     runningEmulators: { [Self.pixel] }, installedAVDs: { [] }, refresh: { _ in })

        _ = try android.find(id: "37201FDJH004VE")
        let simulator = try android.find(id: "2D44ACD5-7343-4889-95B3-670841E23D05")

        #expect(simulator == nil)
        #expect(fake.arguments == [["devices", "-l"], ["-s", "emulator-5554", "shell", "getprop", "sys.boot_completed"]])
    }

    @Test func `should list no Android devices when adb isn't installed`() {
        #expect(AndroidDevices(adb: nil).all.isEmpty)
    }

    @Test func `should list no Android devices when adb fails`() {
        let fake = FakeDevicectl()
        fake.status = 1

        #expect(devices(fake).all.isEmpty)
    }

    @Test func `should give an emulator with a control API its power, screen, every input role, its logs, its packages, its shell and its files`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let emulator = devices(fake, running: [Self.pixel]).all.first

        #expect(emulator?.abilities.names == ["power", "screen", "touch", "buttons", "key", "scroll", "type", "logs", "packages", "shell", "files"])
    }

    @Test func `should list an emulator started without a control API once, by its AVD, driven through adb alone`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing
        let noControl = RunningEmulator(serial: "emulator-5554", avd: "baguette_pixel", control: nil)

        let all = devices(fake, running: [noControl], installed: ["baguette_pixel"]).all

        #expect(all.map(\.id) == ["baguette_pixel", "37201FDJH004VE"])
        #expect(all.first?.abilities.names == ["power", "buttons", "key", "type", "logs", "packages", "shell", "files"])
    }

    @Test func `should name a running emulator by its AVD, the same across boots`() throws {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake, running: [Self.pixel]).all

        #expect(all.map(\.id) == ["baguette_pixel", "37201FDJH004VE"])
        #expect(try devices(fake, running: [Self.pixel]).find(id: "baguette_pixel")?.state == .ready)
    }

    @Test func `should tell one boot of an emulator from the next under the same AVD`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing
        let restarted = RunningEmulator(serial: "emulator-5554", avd: "baguette_pixel", port: 8554, token: "new")

        let first = devices(fake, running: [Self.pixel]).all.first as? BootIdentified
        let again = devices(fake, running: [Self.pixel]).all.first as? BootIdentified
        let next = devices(fake, running: [restarted]).all.first as? BootIdentified

        #expect(first?.boot == again?.boot)
        #expect(first?.boot != next?.boot)
    }

    @Test func `should show a running emulator under its AVD's name and model, as when it is off`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake, running: [Self.pixel]).all

        #expect(all.map(\.name) == ["baguette_pixel", "Pixel 7"])
        #expect(all.first?.kind == DeviceKind(platform: .android, reality: .emulated, model: "baguette_pixel"))
    }

    @Test func `should list an installed emulator that isn't running as off, to be turned on`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        let all = devices(fake, running: [Self.pixel], installed: ["baguette_pixel", "Pixel_9"]).all

        #expect(all.map(\.id) == ["baguette_pixel", "37201FDJH004VE", "Pixel_9"])
        let off = all.last
        #expect(off?.state == .off)
        #expect(off?.kind.reality == .emulated)
        #expect(off?.abilities.names == ["power"])
    }

    @Test func `should give an Android device it can't reach yet no abilities`() {
        let fake = FakeDevicectl()
        fake.output = Self.listing

        // The phone; the unnamed emulator isn't listed at all.
        #expect(devices(fake).all.map { $0.abilities.names } == [[]])
    }
}
