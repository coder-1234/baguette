import Foundation
import Testing
@testable import BaguetteDeviceFamilies

@Suite struct LocalPortsTests {
    @Test func `should take a port something listens on`() throws {
        let (fd, port) = try listening()
        defer { close(fd) }

        #expect(LocalPorts.inUse([port]) == [port])
    }

    @Test func `should free a port once its listener closed, though a closed connection lingers on it`() throws {
        let (listener, port) = try listening()
        let client = try connected(to: port)
        let accepted = accept(listener, nil, nil)
        close(accepted) // The listener's side closes first, so its port lingers in TIME_WAIT.
        close(listener)
        Thread.sleep(forTimeInterval: 0.1)
        close(client)

        #expect(LocalPorts.inUse([port]).isEmpty)
    }

    private func listening() throws -> (Int32, Int) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: 0)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(fd, 1)
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            getsockname(fd, $0, &length) } }
        return (fd, Int(UInt16(bigEndian: bound.sin_port)))
    }

    private func connected(to port: Int) throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var address = loopback(port: port)
        let result = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        try #require(result == 0)
        return fd
    }

    private func loopback(port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return address
    }
}
