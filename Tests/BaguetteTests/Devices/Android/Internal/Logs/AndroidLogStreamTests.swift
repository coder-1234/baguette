import Foundation
import Mockable
import Testing
@testable import Baguette
@testable import BaguetteDeviceFamilies
@testable import BaguetteDevice

/// Streaming an Android device's `adb logcat` through the logs ability, with
/// the logcat child and adb's one-shot calls stood in for.
@Suite("AndroidLogStream")
struct AndroidLogStreamTests {
    final class Captures: @unchecked Sendable {
        var executable: URL?
        var arguments: [String]?
        var onBytes: (@Sendable (Data) -> Void)?
        var onExit: (@Sendable (Int32) -> Void)?
        var terminated = 0
    }

    final class Recorder<T>: @unchecked Sendable {
        var values: [T] = []
        func record(_ v: T) { values.append(v) }
    }

    private let adbPath = URL(fileURLWithPath: "/opt/homebrew/bin/adb")

    private func makeStream(_ adb: FakeDevicectl = FakeDevicectl()) -> (AndroidLogStream, Captures) {
        let sub = MockSubprocess()
        let captures = Captures()
        given(sub).run(executable: .any, arguments: .any, onBytes: .any, onExit: .any)
            .willProduce { exe, args, onBytes, onExit in
                captures.executable = exe
                captures.arguments = args
                captures.onBytes = onBytes
                captures.onExit = onExit
            }
        given(sub).terminate().willProduce { captures.terminated += 1 }
        let stream = AndroidLogStream(
            serial: "emulator-5554",
            adb: AndroidTool(executable: adbPath, makeSubprocess: adb.make),
            subprocess: sub)
        return (stream, captures)
    }

    // MARK: - filter → logcat arguments

    @Test func `should stream only new lines in threadtime at the asked level`() throws {
        let (stream, captures) = makeStream()
        try stream.start(filter: LogFilter(level: .info), onLine: { _ in }, onTerminate: { _ in })

        #expect(captures.executable == adbPath)
        #expect(captures.arguments == ["-s", "emulator-5554", "logcat", "-v", "threadtime", "-T", "1", "*:D"])
    }

    @Test func `should map each level to a logcat priority`() {
        #expect(AndroidLogStream.priority(.debug) == "V")
        #expect(AndroidLogStream.priority(.info) == "D")
        #expect(AndroidLogStream.priority(.default) == "I")
    }

    @Test func `should use brief lines for the compact style`() throws {
        let (stream, captures) = makeStream()
        try stream.start(filter: LogFilter(level: .default, style: .compact), onLine: { _ in }, onTerminate: { _ in })

        #expect(captures.arguments == ["-s", "emulator-5554", "logcat", "-v", "brief", "-T", "1", "*:I"])
    }

    @Test func `should refuse a style logcat can't print`() {
        let (stream, captures) = makeStream()

        #expect(throws: LogStreamError.unsupportedFilter(reason: "style json is not available on Android (use default or compact)")) {
            try stream.start(filter: LogFilter(style: .json), onLine: { _ in }, onTerminate: { _ in })
        }
        #expect(captures.arguments == nil)
    }

    @Test func `should refuse a predicate rather than ignore it`() {
        let (stream, captures) = makeStream()

        #expect(throws: LogStreamError.unsupportedFilter(reason: "predicate is not available on Android (filter by bundleId or level)")) {
            try stream.start(filter: LogFilter(predicate: "subsystem == \"x\""), onLine: { _ in }, onTerminate: { _ in })
        }
        #expect(captures.arguments == nil)
    }

    @Test func `should follow one app by the pid adb finds for its package`() throws {
        let adb = FakeDevicectl()
        adb.output = Data("4242\n".utf8)
        let (stream, captures) = makeStream(adb)

        try stream.start(filter: LogFilter(bundleId: "com.example.app"), onLine: { _ in }, onTerminate: { _ in })

        #expect(adb.arguments == [["-s", "emulator-5554", "shell", "pidof", "com.example.app"]])
        #expect(captures.arguments == ["-s", "emulator-5554", "logcat", "-v", "threadtime", "-T", "1", "--pid=4242", "*:D"])
    }

    @Test func `should refuse to follow an app that isn't running`() {
        let adb = FakeDevicectl()
        adb.status = 1
        let (stream, captures) = makeStream(adb)

        #expect(throws: LogStreamError.appNotRunning(bundleId: "com.example.app")) {
            try stream.start(filter: LogFilter(bundleId: "com.example.app"), onLine: { _ in }, onTerminate: { _ in })
        }
        #expect(captures.arguments == nil)
    }

    // MARK: - lifecycle

    @Test func `should deliver logcat's lines one by one`() throws {
        let (stream, captures) = makeStream()
        let lines = Recorder<String>()
        try stream.start(filter: LogFilter(), onLine: { lines.record($0) }, onTerminate: { _ in })

        captures.onBytes?(Data("a\nb".utf8))
        captures.onBytes?(Data("c\n".utf8))

        #expect(lines.values == ["a", "bc"])
    }

    @Test func `should end once and stop logcat when stopped, however often`() throws {
        let (stream, captures) = makeStream()
        let term = Recorder<Error?>()
        let lines = Recorder<String>()
        try stream.start(filter: LogFilter(), onLine: { lines.record($0) }, onTerminate: { term.record($0) })

        stream.stop()
        stream.stop()
        captures.onExit?(143)
        captures.onBytes?(Data("late\n".utf8))

        #expect(term.values.count == 1)
        #expect(term.values.first ?? nil == nil)
        #expect(captures.terminated == 1)
        #expect(lines.values.isEmpty)
    }

    @Test func `should end with an error when logcat dies on its own`() throws {
        let (stream, captures) = makeStream()
        let term = Recorder<Error?>()
        try stream.start(filter: LogFilter(), onLine: { _ in }, onTerminate: { term.record($0) })

        captures.onExit?(1)
        stream.stop()

        #expect(term.values.count == 1)
        #expect((term.values.first ?? nil) as? LogStreamError == .nonZeroExit(code: 1))
    }

    @Test func `should end with an error when logcat stops cleanly but unasked, as when the device goes`() throws {
        let (stream, captures) = makeStream()
        let term = Recorder<Error?>()
        try stream.start(filter: LogFilter(), onLine: { _ in }, onTerminate: { term.record($0) })

        captures.onExit?(0)

        #expect((term.values.first ?? nil) as? LogStreamError == .streamEnded)
    }

    @Test func `should refuse to start twice`() throws {
        let (stream, _) = makeStream()
        try stream.start(filter: LogFilter(), onLine: { _ in }, onTerminate: { _ in })

        #expect(throws: LogStreamError.alreadyStarted) {
            try stream.start(filter: LogFilter(), onLine: { _ in }, onTerminate: { _ in })
        }
    }

    @Test func `should do nothing when stopped before it started`() {
        let (stream, captures) = makeStream()
        stream.stop()
        #expect(captures.terminated == 0)
    }
}
