import Testing
import Foundation
import Mockable
@testable import Baguette
@testable import BaguetteDevice

/// `GET` / `PUT …/file?path=`: a file on the device the path names, carried
/// as its bytes.
@Suite("Server device file route")
struct DeviceFileRoutesTests {
    private func host() -> (any Devices, MockFiles) {
        let files = MockFiles()
        given(files).read(.value("/sdcard/r.mp4")).willReturn(Data([1, 2]))
        given(files).read(.value("/etc/passwd")).willThrow(FilesError.outside("/etc/passwd"))
        given(files).write(.any, to: .any).willReturn()
        return (routeDevices { $0.register(.files) { files } }, files)
    }

    @Test func `should hand back the bytes of a file on the device the path names`() async {
        let (devices, _) = host()
        let outcome = await Server.readFile(udid: "U", path: "/sdcard/r.mp4", devices: devices)
        #expect(outcome == .read(Data([1, 2])))
    }

    @Test func `should say why when the device's file can't be read`() async {
        let (devices, _) = host()
        let outcome = await Server.readFile(udid: "U", path: "/etc/passwd", devices: devices)
        #expect(outcome == .failed(.outside("/etc/passwd")))
    }

    @Test func `should put a file on the device the path names`() async {
        let (devices, files) = host()
        let outcome = await Server.writeFile(udid: "U", path: "/sdcard/a.txt", data: Data("a".utf8), devices: devices)
        #expect(outcome == .written(1))
        verify(files).write(.value(Data("a".utf8)), to: .value("/sdcard/a.txt")).called(1)
    }

    @Test func `should refuse a file when the device is unknown or no path is named`() async {
        let (devices, _) = host()
        #expect(await Server.readFile(udid: "nope", path: "/a", devices: devices) == .unknownDevice)
        #expect(await Server.readFile(udid: "U", path: "", devices: devices) == .noPath)
    }
}
