import Testing
import Foundation
import Mockable
@testable import Baguette
@testable import BaguetteDevice

/// `POST …/shell`: the body is the same `shell` line the stream socket
/// takes, run on the device that path names.
@Suite("Server shell route")
struct ShellRoutesTests {
    private func host() -> (any Devices, MockShell) {
        let shell = MockShell()
        given(shell).rules.willReturn(.android)
        given(shell).run(.any).willReturn(ShellOutput(status: 0, output: "hi", truncated: false))
        return (routeDevices { $0.register(.shell) { shell } }, shell)
    }

    @Test func `should run a posted command on the device the path names`() async {
        let (devices, _) = host()
        let outcome = await Server.shell(udid: "U", body: #"{"cmd":["echo","hi"]}"#, devices: devices)
        #expect(outcome == .ran(.ran(ShellOutput(status: 0, output: "hi", truncated: false), id: nil)))
    }

    @Test func `should refuse a posted command when the device is unknown`() async {
        let (devices, _) = host()
        let outcome = await Server.shell(udid: "nope", body: #"{"cmd":["ls"]}"#, devices: devices)
        #expect(outcome == .unknownDevice)
    }
}
