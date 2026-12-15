import Foundation
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// An emulated foldable's hinge through the emulator console
/// (`adb emu sensor … hinge-angle0`) — with adb's child process stood in for.
@Suite("EmulatorHinge")
struct EmulatorHingeTests {
    private func hinge(_ fake: FakeDevicectl) -> EmulatorHinge {
        EmulatorHinge(serial: "emulator-5554",
                      adb: AndroidTool(executable: URL(fileURLWithPath: "/opt/homebrew/bin/adb"), makeSubprocess: fake.make))
    }

    @Test func `should read the angle the console reports`() {
        let fake = FakeDevicectl()
        fake.output = Data("hinge-angle0 = 180\nOK\n".utf8)

        #expect(hinge(fake).angle() == HingeAngle(degrees: 180))
        #expect(fake.arguments == [["-s", "emulator-5554", "emu", "sensor", "get", "hinge-angle0"]])
    }

    @Test func `should read a fractional angle`() {
        let fake = FakeDevicectl()
        fake.output = Data("hinge-angle0 = 12.500000\nOK\n".utf8)

        #expect(hinge(fake).angle() == HingeAngle(degrees: 12.5))
    }

    @Test func `should know no angle when the console refuses`() {
        let fake = FakeDevicectl()
        fake.output = Data("KO: unknown sensor name: hinge-angle0\n".utf8)

        #expect(hinge(fake).angle() == nil)
    }

    @Test func `should know no angle when adb fails`() {
        let fake = FakeDevicectl()
        fake.status = 1

        #expect(hinge(fake).angle() == nil)
    }

    @Test func `should fold by setting the hinge angle`() throws {
        let fake = FakeDevicectl()
        fake.output = Data("OK\n".utf8)

        try hinge(fake).fold(to: 0, over: 0.8)

        #expect(fake.arguments == [["-s", "emulator-5554", "emu", "sensor", "set", "hinge-angle0", "0"]])
    }

    @Test func `should throw when the console refuses the angle`() {
        let fake = FakeDevicectl()
        fake.output = Data("KO: bad value\n".utf8)

        #expect(throws: HingeError.self) { try hinge(fake).fold(to: 90, over: 0) }
    }

    @Test func `should tell sweep watchers when a fold begins and ends`() throws {
        let fake = FakeDevicectl()
        fake.output = Data("OK\n".utf8)
        let subject = hinge(fake)
        let events = Events()
        let watch = subject.watchSweeps { events.append($0) }

        try subject.fold(to: 180, over: 0)
        watch.cancel()
        try subject.fold(to: 0, over: 0)

        #expect(events.all == [.began(HingeSweep(from: 180, to: 180, duration: 0)), .ended(.delivered)])
    }

    @Test func `should leave the panel to the angle`() {
        #expect(hinge(FakeDevicectl()).presentingPanel() == nil)
    }
}

private final class Events: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [HingeSweepEvent] = []
    func append(_ e: HingeSweepEvent) { lock.withLock { events.append(e) } }
    var all: [HingeSweepEvent] { lock.withLock { events } }
}
