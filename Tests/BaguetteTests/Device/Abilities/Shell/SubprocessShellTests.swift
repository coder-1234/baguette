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
        #expect(fake.arguments == [["-s", "emulator-5554", "shell", "timeout", "-s", "INT", "-k", "5", "5", "sh", "-c", "'am start -n a/.B'"]])
    }

    @Test func `should stop the command on the emulator itself when it runs past the time allowed`() async throws {
        let fake = FakeDevicectl()
        _ = try await android(fake, timeout: 2.5).run(ShellCommand(["logcat | grep 'x'"], on: .android))
        #expect(fake.arguments == [["-s", "emulator-5554", "shell", "timeout", "-s", "INT", "-k", "5", "3", "sh", "-c", #"'logcat | grep '\''x'\'''"#]])
    }

    @Test func `should run an Android command for as long as its caller asks`() async throws {
        let fake = FakeDevicectl()
        _ = try await android(fake).run(ShellCommand(["screenrecord", "/sdcard/r.mp4"], on: .android, timeout: 90))
        #expect(Array(fake.arguments.first?[7...8] ?? []) == ["5", "90"])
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

    /// A child that records where and how it was started, and exits at once.
    private final class Started: @unchecked Sendable {
        var arguments: [String] = []
        var folder: URL?
        func make() -> any Subprocess {
            let sub = MockSubprocess()
            given(sub).run(executable: .any, arguments: .any, workingDirectory: .any, environment: .any,
                           stdin: .any, onBytes: .any, onExit: .any)
                .willProduce { [self] _, arguments, folder, _, _, _, onExit in
                    self.arguments = arguments; self.folder = folder; onExit(0)
                }
            return sub
        }
    }

    @Test func `should run a simulator subcommand against the leased simulator only`() async throws {
        let started = Started()
        let shell = SubprocessShell.simulator(udid: "U1", deviceSetPath: "/tmp/sets", makeSubprocess: started.make)
        _ = try await shell.run(ShellCommand(["launch", "com.a"], on: .simulator))
        #expect(started.arguments == ["simctl", "--set", "/tmp/sets", "launch", "U1", "com.a"])
    }

    @Test func `should run a simulator subcommand in the device's own folder, so the files it writes stay with the device`() async throws {
        let started = Started()
        let shell = SubprocessShell.simulator(udid: "U1", deviceSetPath: "/tmp/sets", makeSubprocess: started.make)
        _ = try await shell.run(ShellCommand(["io", "recordVideo", "r.mp4"], on: .simulator))
        #expect(started.folder?.path == "/tmp/sets/U1/data/tmp/baguette")
    }

    @Test func `should let a command that runs past its time stop cleanly, keeping what it printed`() async throws {
        let sub = MockSubprocess(), exit = ExitHolder()
        given(sub).run(executable: .any, arguments: .any, onBytes: .any, onExit: .any)
            .willProduce { _, _, onBytes, onExit in onBytes(Data("rec".utf8)); exit.onExit = onExit }
        given(sub).interrupt().willProduce { exit.onExit?(130) }
        given(sub).kill().willReturn()
        let shell = SubprocessShell.android(serial: "e", adb: adb, timeout: 0.05, mostOutput: 10, grace: 0.5,
                                            makeSubprocess: { sub })
        let result = try await shell.run(ShellCommand(["screenrecord", "r.mp4"], on: .android))
        #expect(result == ShellOutput(status: 130, output: "rec", truncated: false))
    }

    @Test func `should give up on a command that does not finish in time`() async throws {
        let sub = MockSubprocess()
        given(sub).run(executable: .any, arguments: .any, onBytes: .any, onExit: .any).willReturn()
        given(sub).interrupt().willReturn()
        given(sub).kill().willReturn()
        let shell = SubprocessShell.android(serial: "e", adb: adb, timeout: 0.05, mostOutput: 10, grace: 0.05,
                                            makeSubprocess: { sub })
        await #expect(throws: ShellRefusal.timedOut) {
            try await shell.run(ShellCommand(["sleep", "100"], on: .android))
        }
    }
}

private final class ExitHolder: @unchecked Sendable {
    var onExit: (@Sendable (Int32) -> Void)?
}
