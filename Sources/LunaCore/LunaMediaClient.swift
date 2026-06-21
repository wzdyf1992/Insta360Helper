import Foundation

public final class LunaMediaClient: Sendable {
    public let host: String
    public let httpPort: Int
    public let controlPort: UInt16
    public let directoryPath: String

    private let session: URLSession
    private let controlSession: LunaControlSession
    private let downloadManager: DownloadManager

    public init(
        host: String = "192.168.42.1",
        httpPort: Int = 80,
        controlPort: UInt16 = 6666,
        directoryPath: String = "/storage_internal/DCIM/Camera01/",
        session: URLSession = .shared,
        controlSession: LunaControlSession? = nil,
        downloadManager: DownloadManager? = nil
    ) {
        self.host = host
        self.httpPort = httpPort
        self.controlPort = controlPort
        self.directoryPath = directoryPath
        self.session = session
        self.controlSession = controlSession ?? LunaControlSession(host: host, port: controlPort)
        self.downloadManager = downloadManager ?? DownloadManager(session: session)
    }

    public var baseDirectoryURL: URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = httpPort == 80 ? nil : httpPort
        components.path = directoryPath.hasPrefix("/") ? directoryPath : "/\(directoryPath)"
        return components.url!
    }

    public func connect() async throws {
        try await controlSession.connect()
    }

    public func disconnect() async {
        await controlSession.disconnect()
    }

    public func fetchAssetIndex() async throws -> [CameraAsset] {
        try await controlSession.withAuthorizedHTTPAccess { [session, baseDirectoryURL] in
            let (data, response) = try await session.data(from: baseDirectoryURL)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw LunaClientError.invalidResponse
            }
            if httpResponse.statusCode == 401 {
                throw LunaClientError.unauthorized
            }
            let html = String(decoding: data, as: UTF8.self)
            let files = LunaDirectoryParser.parseIndex(html: html, baseURL: baseDirectoryURL)
            return AssetIndex.build(from: files)
        }
    }

    public func makePreviewURL(for asset: CameraAsset, source: PreviewSource) -> URL? {
        asset.sourceURL(for: source)
    }

    public func download(
        asset: CameraAsset,
        destination: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void = { _ in }
    ) async throws -> URL {
        try await controlSession.connect()
        return try await downloadManager.download(asset: asset, destination: destination, progress: progress)
    }
}
