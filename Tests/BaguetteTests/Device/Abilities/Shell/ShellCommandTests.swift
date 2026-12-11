import Foundation
import Testing
@testable import BaguetteDevice

/// A command a caller asks a device's shell to run, held to its platform's
/// rules before anything reaches the device: on Android any `adb shell`
/// line but the few that break the emulator or reach the Mac, on a
/// simulator only the `simctl` subcommands that act on that one device.
@Suite("ShellCommand")
struct ShellCommandTests {

    // MARK: - Android

    @Test func `should take an Android command as the words the caller sent`() throws {
        let command = try ShellCommand(["am", "start", "-n", "com.example/.Main"], on: .android)
        #expect(command.words == ["am", "start", "-n", "com.example/.Main"])
    }

    @Test func `should refuse an Android command that would restart or stop the emulator`() {
        for words in [["reboot"], ["setprop", "sys.powerctl", "shutdown"], ["stop"], ["start"],
                      ["svc", "power", "shutdown"], ["su", "0", "id"], ["recovery", "--wipe_data"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .android) }
        }
    }

    @Test func `should refuse an Android command that hides a refused one after a separator`() {
        for words in [["ls;reboot"], ["ls", "&&", "reboot"], ["echo", "$(reboot)"], ["ls", "|", "su"],
                      ["echo `reboot`"], ["ls\nreboot"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .android) }
        }
    }

    @Test func `should refuse an Android command that wipes the device's root`() {
        #expect(throws: ShellRefusal.self) { try ShellCommand(["rm", "-rf", "/"], on: .android) }
    }

    @Test func `should refuse an Android command that reaches the Mac behind the emulator`() {
        #expect(throws: ShellRefusal.self) {
            try ShellCommand(["curl", "http://10.0.2.2:8421/devices"], on: .android)
        }
    }

    @Test func `should take an Android command that only mentions a refused word as an argument`() throws {
        let command = try ShellCommand(["pm", "list", "packages", "reboot"], on: .android)
        #expect(command.words.count == 4)
    }

    // MARK: - simulator

    @Test func `should take a simulator subcommand that acts on the leased device`() throws {
        let command = try ShellCommand(["launch", "com.example.app"], on: .simulator)
        #expect(command.words == ["launch", "com.example.app"])
    }

    @Test func `should refuse a simulator subcommand outside the allowed few`() {
        for words in [["spawn", "/bin/sh"], ["erase"], ["delete"], ["shutdown"], ["boot"],
                      ["create", "x", "y"], ["addmedia", "/etc/passwd"], ["io", "screenshot", "/tmp/x"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .simulator) }
        }
    }

    @Test func `should refuse a simulator command that names a file on the Mac`() {
        for words in [["launch", "--stdout=/tmp/out", "com.example.app"], ["launch", "--console", "com.example.app"],
                      ["openurl", "file:///etc/passwd"], ["launch", "~/x"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .simulator) }
        }
    }

    // MARK: - either

    @Test func `should refuse an empty command`() {
        #expect(throws: ShellRefusal.self) { try ShellCommand([], on: .android) }
        #expect(throws: ShellRefusal.self) { try ShellCommand([""], on: .simulator) }
    }

    @Test func `should refuse a command longer than a device shell takes`() {
        #expect(throws: ShellRefusal.self) {
            try ShellCommand(["echo", String(repeating: "a", count: ShellCommand.longest + 1)], on: .android)
        }
    }
}
