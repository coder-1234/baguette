import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// A device's shell as a child process — `adb -s <serial> shell …` or
/// `xcrun simctl <sub> <udid> …` — with the child stood in for.
@Suite("SubprocessShell")
struct SubprocessShellTests {
    private let adb = URL(fileURLWithPath: "/opt/homebrew/bin/adb")

    private func android(_ fake: FakeDevicectl, timeout: TimeInterval = 5, most: Int = 1024) -> SubprocessShell {
        .android(serial: "emulator-5554", adb: adb, timeout: timeout, mostOutput: most, makeSubprocess: fake.make)
    }

    @Test func `should run an Android command on the leased emulator only`() async throws {
        let fake = FakeDevicectl()
        _ = try await android(fake).run(ShellCommand(["am", "start", "-n", "a/.B"], on: .android))
        #expect(fake.arguments == [["-s", "emulator-5554", "shell", "timeout", "-s", "KILL", "5", "sh", "-c", "'am start -n a/.B'"]])
    }

    @Test func `should stop the command on the emulator itself when it runs past the time allowed`() async throws {
        let fake = FakeDevicectl()
        _ = try await android(fake, timeout: 2.5).run(ShellCommand(["logcat | grep 'x'"], on: .android))
        #expect(fake.arguments == [["-s", "emulator-5554", "shell", "timeout", "-s", "KILL", "3", "sh", "-c", #"'logcat | grep '\''x'\'''"#]])
    }

    @Test func `should hand back what the command printed and how it exited`() async throws {
        let fake = FakeDevicectl()
        fake.output = Data("package:com.a\n".utf8)
        fake.status = 3
        let result = try await android(fake).run(ShellCommand(["pm", "list", "packages"], on: .android))
        #expect(result == ShellOutput(status: 3, output: "package:com.a\n", truncated: false))
    }

    @Test func `should cut the output short when the command prints more than allowed`() async throws {
        let fake = FakeDevicectl()
        fake.output = Data(String(repeating: "x", count: 50).utf8)
        let result = try await android(fake, most: 10).run(ShellCommand(["dumpsys"], on: .android))
        #expect(result.output.count == 10)
        #expect(result.truncated)
    }

    @Test func `should run a simulator subcommand against the leased simulator only`() async throws {
        let fake = FakeDevicectl()
        let shell = SubprocessShell.simulator(udid: "U1", deviceSetPath: nil, makeSubprocess: fake.make)
        _ = try await shell.run(ShellCommand(["launch", "com.a"], on: .simulator))
        #expect(fake.arguments == [["simctl", "launch", "U1", "com.a"]])
    }

    @Test func `should run a simulator subcommand in the simulator's own device set when it has one`() async throws {
        let fake = FakeDevicectl()
        let shell = SubprocessShell.simulator(udid: "U1", deviceSetPath: "/sets/a", makeSubprocess: fake.make)
        _ = try await shell.run(ShellCommand(["listapps"], on: .simulator))
        #expect(fake.arguments == [["simctl", "--set", "/sets/a", "listapps", "U1"]])
    }

    @Test func `should give up on a command that does not finish in time`() async throws {
        let sub = MockSubprocess()
        given(sub).run(executable: .any, arguments: .any, onBytes: .any, onExit: .any).willReturn()
        given(sub).terminate().willReturn()
        let shell = SubprocessShell.android(serial: "e", adb: adb, timeout: 0.05, mostOutput: 10, makeSubprocess: { sub })
        await #expect(throws: ShellRefusal.timedOut) {
            try await shell.run(ShellCommand(["sleep", "100"], on: .android))
        }
    }
}
