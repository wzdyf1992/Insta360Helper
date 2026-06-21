import Foundation
import Testing
@testable import LunaCore

struct LunaControlSessionTests {
    @Test
    func authPayloadsMatchReferenceHandshake() {
        #expect(LunaControlSession.authPayloads[0] == Data([
            0x55, 0x43, 0x44, 0x32, 0x01, 0x0C, 0x05, 0x0F,
            0x00, 0x00, 0x00, 0x00, 0x37, 0x05, 0x47, 0x7C,
        ]))
        #expect(LunaControlSession.authPayloads[1] == Data([
            0x55, 0x43, 0x44, 0x32, 0x01, 0x0C, 0x04, 0x10,
            0x0F, 0x00, 0x00, 0x00, 0x08, 0x00, 0x02, 0x01,
            0x00, 0x00, 0x80, 0x00, 0x00, 0x08, 0x30, 0x08,
            0x0F, 0x08, 0x0B, 0x7C, 0x00, 0x8E, 0x7C,
        ]))
    }

    @Test
    func connectSendsHandshakeBytesToAuthPort() async throws {
        let server = try TestAuthServer()
        let port = try await server.start()
        defer { server.stop() }

        let session = LunaControlSession(host: "127.0.0.1", port: port, keepAliveInterval: .seconds(60))
        try await session.connect()
        await session.disconnect()
        try await Task.sleep(for: .milliseconds(200))

        let expected = LunaControlSession.authPayloads.reduce(into: Data()) { partial, next in
            partial.append(next)
        }
        #expect(server.joinedData() == expected)
    }

    @Test
    func refreshReconnectsAfterServerDropsConnection() async throws {
        let server = try TestAuthServer(closeAfterFirstReceive: true)
        let port = try await server.start()
        defer { server.stop() }

        let session = LunaControlSession(host: "127.0.0.1", port: port, keepAliveInterval: .seconds(60))
        try await session.connect()
        try await Task.sleep(for: .milliseconds(100))
        try await session.refresh()
        await session.disconnect()

        #expect(server.connectionCount() >= 2)
    }
}
