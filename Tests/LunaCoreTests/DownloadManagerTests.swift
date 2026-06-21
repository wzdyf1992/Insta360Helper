import Foundation
import Testing
@testable import LunaCore

struct DownloadManagerTests {
    @Test
    func downloadResumesFromPartialFileUsingRange() async throws {
        let payload = Data("abcdefghijklmno".utf8)
        let server = try TestHTTPServer { request in
            let range = request.headers["Range"]
            if let range, range == "bytes=0-0" {
                return TestHTTPResponse(
                    statusCode: 206,
                    headers: [
                        "Content-Range": "bytes 0-0/\(payload.count)",
                        "Content-Length": "1",
                    ],
                    body: Data(payload.prefix(1))
                )
            }

            if let range, range == "bytes=4-" {
                return TestHTTPResponse(
                    statusCode: 206,
                    headers: [
                        "Content-Range": "bytes 4-\(payload.count - 1)/\(payload.count)",
                        "Content-Length": "\(payload.count - 4)",
                    ],
                    body: payload.dropFirst(4)
                )
            }

            return TestHTTPResponse(
                statusCode: 200,
                headers: ["Content-Length": "\(payload.count)"],
                body: payload
            )
        }
        let port = try await server.start()
        defer { server.stop() }

        let asset = CameraAsset(
            id: "vid_1",
            displayName: "VID_1",
            createdAt: nil,
            kind: .video,
            mp4URL: URL(string: "http://127.0.0.1:\(port)/VID_1.mp4")!,
            lrvURL: nil,
            imageURL: nil,
            mp4Size: Int64(payload.count),
            lrvSize: nil,
            imageSize: nil
        )

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let partialURL = tempDir.appendingPathComponent("VID_1.mp4.part")
        try Data(payload.prefix(4)).write(to: partialURL)

        let manager = DownloadManager()
        let destination = try await manager.download(asset: asset, destination: tempDir)

        #expect(destination.lastPathComponent == "VID_1.mp4")
        #expect(try Data(contentsOf: destination) == payload)
    }
}
