import Foundation

public enum PreviewSource: String, CaseIterable, Identifiable, Sendable {
    case mp4

    public var id: String { rawValue }

    public var title: String {
        "MP4"
    }
}

public enum ConnectionState: String, Sendable {
    case disconnected
    case connecting
    case authorized
    case failed
}

public enum DownloadState: String, Sendable {
    case idle
    case downloading
    case paused
    case completed
    case failed
}

public enum LunaFileType: String, Sendable {
    case mp4
    case lrv
    case jpg
}

public enum CameraAssetKind: String, Sendable {
    case video
    case image
}

public struct RemoteMediaFile: Hashable, Sendable {
    public let name: String
    public let url: URL
    public let createdAt: Date?
    public let sizeBytes: Int64?
    public let type: LunaFileType

    public init(name: String, url: URL, createdAt: Date?, sizeBytes: Int64?, type: LunaFileType) {
        self.name = name
        self.url = url
        self.createdAt = createdAt
        self.sizeBytes = sizeBytes
        self.type = type
    }

    public var stem: String {
        let extensionLength = name.split(separator: ".").last?.count ?? 0
        guard extensionLength > 0 else {
            return name
        }
        return String(name.dropLast(extensionLength + 1))
    }
}

public struct CameraAsset: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let createdAt: Date?
    public let kind: CameraAssetKind
    public let mp4URL: URL?
    public let lrvURL: URL?
    public let imageURL: URL?
    public let mp4Size: Int64?
    public let lrvSize: Int64?
    public let imageSize: Int64?

    public init(
        id: String,
        displayName: String,
        createdAt: Date?,
        kind: CameraAssetKind,
        mp4URL: URL?,
        lrvURL: URL?,
        imageURL: URL? = nil,
        mp4Size: Int64?,
        lrvSize: Int64?,
        imageSize: Int64? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.createdAt = createdAt
        self.kind = kind
        self.mp4URL = mp4URL
        self.lrvURL = lrvURL
        self.imageURL = imageURL
        self.mp4Size = mp4Size
        self.lrvSize = lrvSize
        self.imageSize = imageSize
    }

    public var defaultPreviewSource: PreviewSource {
        return .mp4
    }

    public var availablePreviewSources: [PreviewSource] {
        canPreview ? [.mp4] : []
    }

    public var preferredDownloadSource: PreviewSource {
        .mp4
    }

    public var isVisibleInApp: Bool {
        switch kind {
        case .image:
            return true
        case .video:
            return mp4URL != nil
        }
    }

    public var canPreview: Bool {
        previewURL != nil
    }

    public var previewURL: URL? {
        switch kind {
        case .video:
            return mp4URL
        case .image:
            return imageURL
        }
    }

    public var thumbnailURL: URL? {
        switch kind {
        case .video:
            return mp4URL ?? lrvURL
        case .image:
            return imageURL
        }
    }

    public var downloadURL: URL? {
        switch kind {
        case .video:
            return mp4URL ?? lrvURL
        case .image:
            return imageURL
        }
    }

    public var downloadSize: Int64? {
        switch kind {
        case .video:
            return mp4Size ?? lrvSize
        case .image:
            return imageSize
        }
    }

    public func filename(for source: PreviewSource) -> String? {
        switch kind {
        case .video:
            return (mp4URL ?? lrvURL)?.lastPathComponent
        case .image:
            return imageURL?.lastPathComponent
        }
    }

    public func sourceURL(for source: PreviewSource) -> URL? {
        switch kind {
        case .video:
            return mp4URL ?? lrvURL
        case .image:
            return imageURL
        }
    }

    public func sourceSize(for source: PreviewSource) -> Int64? {
        switch kind {
        case .video:
            return mp4Size ?? lrvSize
        case .image:
            return imageSize
        }
    }
}

public struct DownloadProgress: Sendable, Equatable {
    public let fileName: String
    public let downloadedBytes: Int64
    public let totalBytes: Int64?
    public let bytesPerSecond: Double

    public init(fileName: String, downloadedBytes: Int64, totalBytes: Int64?, bytesPerSecond: Double) {
        self.fileName = fileName
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.bytesPerSecond = bytesPerSecond
    }
}

public enum LunaClientError: LocalizedError, Sendable, Equatable {
    case invalidResponse
    case unauthorized
    case unsupportedFileType
    case noPreviewSource
    case noDownloadSource
    case incompleteDownload(expected: Int64, actual: Int64)
    case unexpectedStatusCode(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "相机返回了无法识别的响应。"
        case .unauthorized:
            return "相机尚未授权，请重新连接 Luna Wi-Fi。"
        case .unsupportedFileType:
            return "当前文件类型不支持。"
        case .noPreviewSource:
            return "这个素材没有可预览的视频源。"
        case .noDownloadSource:
            return "这个素材没有可下载的视频源。"
        case let .incompleteDownload(expected, actual):
            return "下载不完整：\(actual)/\(expected) 字节。"
        case let .unexpectedStatusCode(code):
            return "下载时遇到异常状态码：\(code)。"
        }
    }
}
