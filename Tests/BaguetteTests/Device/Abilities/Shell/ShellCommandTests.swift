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

    @Test func `should refuse an Android command that powers the emulator off`() {
        for words in [["reboot", "-p"], ["shutdown"], ["svc", "power", "shutdown"], ["setprop", "sys.powerctl", "shutdown"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .android) }
        }
    }

    @Test func `should take an Android command that only changes the emulator itself`() throws {
        for words in [["reboot"], ["setprop", "persist.sys.locale", "fr-FR"], ["stop"], ["start"], ["su", "0", "id"],
                      ["rm", "-rf", "/data/local/tmp/x"], ["am", "dumpheap", "com.a", "/data/local/tmp/h.hprof"]] {
            #expect(try ShellCommand(words, on: .android).words == words)
        }
    }

    @Test func `should refuse an Android command that hides a power-off after a separator`() {
        for words in [["ls;shutdown"], ["ls", "&&", "reboot", "-p"], ["echo", "$(shutdown)"], ["echo `shutdown`"], ["ls\nshutdown"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .android) }
        }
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

    @Test func `should refuse a simulator subcommand that changes the simulators the Mac keeps or runs a Mac program`() {
        for words in [["spawn", "sh"], ["erase"], ["delete"], ["shutdown"], ["boot"], ["clone", "x"], ["rename", "x"],
                      ["create", "x", "y"], ["pair", "x"], ["unpair"], ["runtime", "list"], ["upgrade", "x"], ["diagnose"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .simulator) }
        }
    }

    @Test func `should take any other simulator subcommand, its files kept in the device's own folder`() throws {
        for words in [["io", "recordVideo", "r.mp4"], ["io", "screenshot", "s.png"], ["status_bar", "override", "--time", "9:41"],
                      ["location", "set", "12.9,77.6"], ["addmedia", "photo.jpg"], ["push", "com.a", "p.json"],
                      ["get_app_container", "com.a", "data"], ["ui", "appearance", "dark"], ["launch", "--stdout=out.txt", "com.a"]] {
            #expect(try ShellCommand(words, on: .simulator).words == words)
        }
    }

    @Test func `should refuse a simulator command that names a file on the Mac`() {
        for words in [["launch", "--stdout=/tmp/out", "com.example.app"], ["addmedia", "../../x.jpg"],
                      ["openurl", "file:///etc/passwd"], ["launch", "~/x"], ["io", "recordVideo", "a/../../r.mp4"]] {
            #expect(throws: ShellRefusal.self) { try ShellCommand(words, on: .simulator) }
        }
    }

    // MARK: - either

    @Test func `should refuse an empty command`() {
        #expect(throws: ShellRefusal.self) { try ShellCommand([], on: .android) }
        #expect(throws: ShellRefusal.self) { try ShellCommand([""], on: .simulator) }
    }

    @Test func `should give a command the time its caller asks for, within the most a shell allows`() throws {
        #expect(try ShellCommand(["ls"], on: .android).timeout == nil)
        #expect(try ShellCommand(["ls"], on: .android, timeout: 90).timeout == 90)
        #expect(try ShellCommand(["ls"], on: .android, timeout: 9000).timeout == ShellCommand.longestTimeout)
        #expect(try ShellCommand(["ls"], on: .android, timeout: 0).timeout == 1)
    }

    @Test func `should refuse a command longer than a device shell takes`() {
        #expect(throws: ShellRefusal.self) {
            try ShellCommand(["echo", String(repeating: "a", count: ShellCommand.longest + 1)], on: .android)
        }
    }
}
