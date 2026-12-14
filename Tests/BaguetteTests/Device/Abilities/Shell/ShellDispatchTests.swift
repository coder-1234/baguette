import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDevice

/// A `shell` line — from the stream socket or `POST …/shell` — run on the
/// device's shell and answered with one `shell_result` frame carrying the
/// caller's `id`.
@Suite("ShellDispatch")
struct ShellDispatchTests {
    private func shell(_ rules: ShellCommand.Rules, answer: ShellOutput = .init(status: 0, output: "ok", truncated: false))
        -> MockShell {
        let shell = MockShell()
        given(shell).rules.willReturn(rules)
        given(shell).run(.any).willReturn(answer)
        return shell
    }

    @Test func `should leave a line that isn't a shell command to the next handler`() async {
        let outcome = await ShellDispatch.dispatch(line: #"{"type":"tap","x":1}"#, shell: shell(.android))
        #expect(outcome == .notShell)
    }

    @Test func `should run a shell command and answer with its output and the caller's id`() async {
        let outcome = await ShellDispatch.dispatch(
            line: #"{"type":"shell","id":"7","cmd":["pm","list","packages"]}"#, shell: shell(.android))
        #expect(outcome.resultFrame
            == #"{"type":"shell_result","id":"7","ok":true,"status":0,"output":"ok","truncated":false}"#)
    }

    @Test func `should give a command the time its caller asks for`() async {
        let mock = shell(.android)
        _ = await ShellDispatch.dispatch(line: #"{"type":"shell","cmd":"screenrecord r.mp4","timeout":90}"#, shell: mock)
        verify(mock).run(.value(try! ShellCommand(["screenrecord r.mp4"], on: .android, timeout: 90))).called(1)
    }

    @Test func `should take an Android command given as one line`() async {
        let mock = shell(.android)
        _ = await ShellDispatch.dispatch(line: #"{"type":"shell","cmd":"am start -n a/.B"}"#, shell: mock)
        verify(mock).run(.value(try! ShellCommand(["am start -n a/.B"], on: .android))).called(1)
    }

    @Test func `should keep each word of an Android command given as a list whole when it holds shell characters`() async {
        let mock = shell(.android)
        _ = await ShellDispatch.dispatch(
            line: #"{"type":"shell","cmd":["am","start","-d","https://x/a?b=1&c=2;id","it's"]}"#, shell: mock)
        verify(mock).run(.value(try! ShellCommand(
            [#"'am' 'start' '-d' 'https://x/a?b=1&c=2;id' 'it'\''s'"#], on: .android))).called(1)
    }

    @Test func `should split a simulator command given as one line into its words`() async {
        let mock = shell(.simulator)
        _ = await ShellDispatch.dispatch(line: #"{"type":"shell","cmd":"launch  com.a"}"#, shell: mock)
        verify(mock).run(.value(try! ShellCommand(["launch", "com.a"], on: .simulator))).called(1)
    }

    @Test func `should answer a refusal without running anything when the command is not allowed`() async {
        let mock = shell(.android)
        let outcome = await ShellDispatch.dispatch(line: #"{"type":"shell","id":1,"cmd":["shutdown"]}"#, shell: mock)
        #expect(outcome == .refused("not allowed: powering the emulator off", id: "1"))
        #expect(outcome.resultFrame == #"{"type":"shell_result","id":"1","ok":false,"error":"not allowed: powering the emulator off"}"#)
        verify(mock).run(.any).called(0)
    }

    @Test func `should recognise a shell line before running it`() {
        #expect(ShellDispatch.isShell(#"{"type":"shell","cmd":"ls"}"#))
        #expect(!ShellDispatch.isShell(#"{"type":"tap","note":"shell"}"#))
    }

    @Test func `should answer a failure when the shell could not run the command`() async {
        let mock = MockShell()
        given(mock).rules.willReturn(.android)
        given(mock).run(.any).willThrow(ShellRefusal.timedOut)
        let outcome = await ShellDispatch.dispatch(line: #"{"type":"shell","cmd":["sleep","9"]}"#, shell: mock)
        #expect(outcome == .failed("command didn't finish in time", id: nil))
    }
}
