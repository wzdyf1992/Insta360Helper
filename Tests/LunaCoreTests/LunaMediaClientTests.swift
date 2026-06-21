import Foundation
import Testing
@testable import LunaCore

struct LunaMediaClientTests {
    @Test
    func fetchAssetIndexAuthorizesThenLoadsCameraDirectory() async throws {
        let authServer = try TestAuthServer()
        let authPort = try await authServer.start()
        defer { authServer.stop() }

        let html = """
        <a href="VID_100.mp4">VID_100.mp4</a> 14-Jun-2026 12:13 11M
        <a href="VID_100.lrv">VID_100.lrv</a> 14-Jun-2026 12:13 2M
        """

        let httpServer = try TestHTTPServer { request in
            #expect(request.path == "/storage_internal/DCIM/Camera01/")
            return TestHTTPResponse(
                statusCode: 200,
                headers: ["Content-Type": "text/html; charset=utf-8"],
                body: Data(html.utf8)
            )
        }
        let httpPort = try await httpServer.start()
        defer { httpServer.stop() }

        let client = LunaMediaClient(
            host: "127.0.0.1",
            httpPort: httpPort,
            controlPort: authPort
        )

        let assets = try await client.fetchAssetIndex()

        #expect(assets.count == 1)
        #expect(assets[0].displayName == "VID_100")
        #expect(assets[0].defaultPreviewSource == .mp4)
        #expect(authServer.connectionCount() == 1)
    }
}
