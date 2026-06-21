import AVFoundation
import AVKit
import AppKit
import Foundation
import ImageIO
import LunaCore

@MainActor
final class AppViewModel: ObservableObject {
    @Published var connectionState: ConnectionState = .disconnected
    @Published var connectionMessage = "未连接，请先让 mac 连上 Luna Wi-Fi。"
    @Published var assets: [CameraAsset] = []
    @Published var selectedAssetIDs: Set<CameraAsset.ID> = []
    @Published var downloadFolderURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Downloads")
        .appendingPathComponent("LunaHelper", isDirectory: true)
    @Published var currentDownloadAssetID: CameraAsset.ID?
    @Published var downloadStates: [CameraAsset.ID: DownloadState] = [:]
    @Published var downloadProgress: [CameraAsset.ID: DownloadProgress] = [:]
    @Published var lastErrorMessage: String?
    @Published var logMessages: [String] = []
    @Published var previewAsset: CameraAsset?
    @Published var displayedAssetLimit: Int = 32
    @Published var thumbnailTileWidth: CGFloat = 300
    @Published var isLogSectionExpanded: Bool = true

    let player = AVPlayer()

    private let client: LunaMediaClient
    private var downloadTask: Task<Void, Never>?
    @Published private(set) var thumbnailCache: [CameraAsset.ID: NSImage] = [:]
    private var thumbnailQueue: [CameraAsset] = []
    private var queuedThumbnailIDs: Set<CameraAsset.ID> = []
    private var thumbnailPumpTask: Task<Void, Never>?
    private var selectionAnchorID: CameraAsset.ID?
    private var previewSequence: [CameraAsset] = []

    init(client: LunaMediaClient = LunaMediaClient()) {
        self.client = client
        appendLog("应用已启动。")
    }

    var visibleAssets: [CameraAsset] {
        assets.filter(\.isVisibleInApp)
    }

    var displayedAssets: [CameraAsset] {
        Array(visibleAssets.prefix(displayedAssetLimit))
    }

    var hasMoreAssets: Bool {
        visibleAssets.count > displayedAssets.count
    }

    var isPreviewPresented: Bool {
        previewAsset != nil
    }

    var isDownloading: Bool {
        currentDownloadAssetID != nil
    }

    var selectedAssets: [CameraAsset] {
        visibleAssets.filter { selectedAssetIDs.contains($0.id) }
    }

    func connectAndLoad() {
        guard !isDownloading else {
            appendLog("下载进行中，暂不刷新连接。")
            return
        }

        connectionState = .connecting
        connectionMessage = "正在连接 Luna..."
        lastErrorMessage = nil

        Task {
            do {
                let assets = try await client.fetchAssetIndex()
                await MainActor.run {
                    self.assets = assets
                    self.displayedAssetLimit = min(48, assets.count)
                    self.connectionState = .authorized
                    self.connectionMessage = "已连接 Luna，共 \(assets.count) 个素材。"
                    self.appendLog("已读取 \(assets.count) 个素材。")
                    self.reconcileDownloadStates()
                    self.thumbnailCache.removeAll()
                    self.thumbnailQueue.removeAll()
                    self.queuedThumbnailIDs.removeAll()
                    self.thumbnailPumpTask?.cancel()
                    self.thumbnailPumpTask = nil
                    self.selectionAnchorID = nil
                    self.previewSequence = self.visibleAssets
                    self.enqueueThumbnails(Array(self.displayedAssets.prefix(12)))
                }
            } catch {
                await MainActor.run {
                    self.connectionState = .failed
                    self.connectionMessage = error.localizedDescription
                    self.lastErrorMessage = error.localizedDescription
                    self.appendLog("连接失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func disconnect() {
        closePreview()
        downloadTask?.cancel()
        downloadTask = nil
        Task {
            await client.disconnect()
        }
        connectionState = .disconnected
        connectionMessage = "已断开。"
        appendLog("连接已断开。")
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = downloadFolderURL

        if panel.runModal() == .OK, let url = panel.url {
            downloadFolderURL = url
            appendLog("下载目录已切换到 \(url.path)。")
            reconcileDownloadStates()
        }
    }

    func handleKeyEvent(_ event: NSEvent) {
        switch event.keyCode {
        case 49:
            if selectedAssetIDs.count == 1, let asset = selectedAssets.first {
                openPreview(for: asset)
            }
        case 123, 126:
            navigatePreview(by: -1)
        case 124, 125:
            navigatePreview(by: 1)
        default:
            break
        }
    }

    func isSelected(_ asset: CameraAsset) -> Bool {
        selectedAssetIDs.contains(asset.id)
    }

    func toggleSelection(_ asset: CameraAsset) {
        if selectedAssetIDs.contains(asset.id) {
            selectedAssetIDs.remove(asset.id)
        } else {
            selectedAssetIDs.insert(asset.id)
        }
        selectionAnchorID = asset.id
    }

    func selectSingle(_ asset: CameraAsset) {
        selectedAssetIDs = [asset.id]
        selectionAnchorID = asset.id
    }

    func handleAssetClick(_ asset: CameraAsset, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            toggleSelection(asset)
            return
        }

        if modifiers.contains(.shift),
           let anchorID = selectionAnchorID,
           let anchorIndex = visibleAssets.firstIndex(where: { $0.id == anchorID }),
           let currentIndex = visibleAssets.firstIndex(where: { $0.id == asset.id }) {
            let lower = min(anchorIndex, currentIndex)
            let upper = max(anchorIndex, currentIndex)
            selectedAssetIDs = Set(visibleAssets[lower...upper].map(\.id))
            return
        }

        selectSingle(asset)
    }

    func navigatePreview(by offset: Int) {
        guard !previewSequence.isEmpty, let previewAsset else {
            return
        }
        guard let currentIndex = previewSequence.firstIndex(where: { $0.id == previewAsset.id }) else {
            return
        }

        let nextIndex = (currentIndex + offset + previewSequence.count) % previewSequence.count
        let nextAsset = previewSequence[nextIndex]
        guard nextAsset.id != previewAsset.id else {
            return
        }
        openPreview(for: nextAsset)
    }

    func openPreview(for asset: CameraAsset) {
        guard !isDownloading else {
            appendLog("下载进行中，暂不打开新的预览。")
            return
        }
        guard asset.isVisibleInApp else {
            appendLog("该素材当前不显示在界面里。")
            return
        }

        guard let url = asset.previewURL else {
            lastErrorMessage = LunaClientError.noPreviewSource.localizedDescription
            return
        }

        selectedAssetIDs = [asset.id]
        previewAsset = asset
        previewSequence = visibleAssets
        if asset.kind == .image {
            appendLog("开始预览图片 \(asset.displayName)。")
        } else {
            replacePlayerItem(url: url)
            appendLog("开始预览视频 \(asset.displayName)。")
        }
    }

    func closePreview() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let previewAsset {
            appendLog("停止预览 \(previewAsset.displayName)。")
        }
        previewAsset = nil
    }

    func startDownloadSelected() {
        startDownload(items: selectedAssets)
    }

    func startDownload(for asset: CameraAsset) {
        startDownload(items: [asset])
    }

    private func startDownload(items: [CameraAsset]) {
        guard !items.isEmpty else {
            appendLog("请先选择至少一个素材。")
            return
        }
        guard currentDownloadAssetID == nil else {
            appendLog("已有下载任务正在进行。")
            return
        }

        if previewAsset != nil {
            closePreview()
            appendLog("已停止预览，准备下载。")
        }

        let destinationFolder = downloadFolderURL
        let queue = items.filter { asset in
            downloadState(for: asset) != .completed || !FileManager.default.fileExists(atPath: localDestinationURL(for: asset).path)
        }
        guard !queue.isEmpty else {
            appendLog("所选素材已经全部下载完成。")
            return
        }

        downloadTask = Task {
            do {
                for asset in queue {
                    if Task.isCancelled {
                        break
                    }
                    await MainActor.run {
                        self.currentDownloadAssetID = asset.id
                        self.downloadStates[asset.id] = .downloading
                    }

                    let destinationURL = try await client.download(asset: asset, destination: destinationFolder) { [weak self] progress in
                        Task { @MainActor in
                            self?.downloadProgress[asset.id] = progress
                        }
                    }

                    await MainActor.run {
                        self.downloadStates[asset.id] = .completed
                        self.appendLog("下载完成：\(destinationURL.lastPathComponent)")
                    }
                }
                await MainActor.run {
                    self.currentDownloadAssetID = nil
                    self.downloadTask = nil
                }
            } catch is CancellationError {
                await MainActor.run {
                    if let assetID = self.currentDownloadAssetID {
                        self.downloadStates[assetID] = .paused
                    }
                    self.currentDownloadAssetID = nil
                    self.downloadTask = nil
                    self.appendLog("下载已取消，可继续。")
                }
            } catch {
                await MainActor.run {
                    if let assetID = self.currentDownloadAssetID {
                        self.downloadStates[assetID] = .failed
                    }
                    self.currentDownloadAssetID = nil
                    self.downloadTask = nil
                    self.lastErrorMessage = error.localizedDescription
                    self.appendLog("下载失败：\(error.localizedDescription)")
                }
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func downloadState(for asset: CameraAsset) -> DownloadState {
        if let state = downloadStates[asset.id] {
            return state
        }
        if FileManager.default.fileExists(atPath: localDestinationURL(for: asset).path) {
            return .completed
        }
        if FileManager.default.fileExists(atPath: partialURL(for: asset).path) {
            return .paused
        }
        return .idle
    }

    func progressText(for asset: CameraAsset) -> String {
        guard let progress = downloadProgress[asset.id] else {
            return downloadStateText(for: asset)
        }
        let total = progress.totalBytes.map(Self.formatBytes) ?? "未知"
        return "\(Self.formatBytes(progress.downloadedBytes)) / \(total)"
    }

    func formattedDate(for asset: CameraAsset) -> String {
        guard let createdAt = asset.createdAt else {
            return "-"
        }
        return Self.dateFormatter.string(from: createdAt)
    }

    func thumbnailText(for asset: CameraAsset) -> String {
        switch asset.kind {
        case .image:
            return "JPG"
        case .video:
            return "MP4"
        }
    }

    func thumbnailImage(for asset: CameraAsset) -> NSImage? {
        thumbnailCache[asset.id]
    }

    func requestThumbnailIfNeeded(for asset: CameraAsset) {
        guard asset.isVisibleInApp else {
            return
        }
        guard thumbnailCache[asset.id] == nil, !queuedThumbnailIDs.contains(asset.id) else {
            return
        }
        enqueueThumbnails([asset])
    }

    func resetThumbnailWindow() {
        displayedAssetLimit = min(32, visibleAssets.count)
        enqueueThumbnails(Array(displayedAssets))
    }

    func loadMoreAssetsIfNeeded(triggeredBy asset: CameraAsset? = nil) {
        guard hasMoreAssets else {
            return
        }

        if let asset, displayedAssets.last?.id != asset.id {
            return
        }

        let oldLimit = displayedAssetLimit
        let nextLimit = min(visibleAssets.count, displayedAssetLimit + 36)
        guard nextLimit > displayedAssetLimit else {
            return
        }
        displayedAssetLimit = nextLimit
        enqueueThumbnails(Array(visibleAssets[oldLimit..<nextLimit]))
        appendLog("已加载更多素材，当前显示 \(displayedAssets.count) 个。")
    }

    func gridLayout(for availableWidth: CGFloat) -> GridLayout {
        let spacing: CGFloat = 18
        let desiredWidth = max(150, min(600, thumbnailTileWidth))
        let rawColumns = Int((availableWidth + spacing) / (desiredWidth + spacing))
        let columns = max(2, min(10, rawColumns))
        let itemWidth = floor((availableWidth - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        let thumbnailHeight = max(112, floor(itemWidth * 0.56))
        let cardHeight = thumbnailHeight + 106
        return GridLayout(
            columns: columns,
            itemWidth: itemWidth,
            thumbnailHeight: thumbnailHeight,
            cardHeight: cardHeight,
            spacing: spacing
        )
    }

    func toggleLogSection() {
        isLogSectionExpanded.toggle()
    }

    private func localDestinationURL(for asset: CameraAsset) -> URL {
        let name = asset.filename(for: .mp4) ?? asset.displayName
        return downloadFolderURL.appendingPathComponent(name)
    }

    private func partialURL(for asset: CameraAsset) -> URL {
        let destination = localDestinationURL(for: asset)
        return destination.deletingPathExtension()
            .appendingPathExtension(destination.pathExtension + ".part")
    }

    private func downloadStateText(for asset: CameraAsset) -> String {
        switch downloadState(for: asset) {
        case .idle:
            return "未下载"
        case .downloading:
            return "下载中"
        case .paused:
            return "可继续"
        case .completed:
            return "已完成"
        case .failed:
            return "失败"
        }
    }

    private func replacePlayerItem(url: URL) {
        let item = AVPlayerItem(url: url)
        player.automaticallyWaitsToMinimizeStalling = true
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func enqueueThumbnails(_ assets: [CameraAsset]) {
        let newAssets = assets.filter { asset in
            !queuedThumbnailIDs.contains(asset.id) && thumbnailCache[asset.id] == nil && asset.isVisibleInApp
        }
        guard !newAssets.isEmpty else {
            return
        }

        for asset in newAssets {
            queuedThumbnailIDs.insert(asset.id)
            thumbnailQueue.append(asset)
        }
        startThumbnailPumpIfNeeded()
    }

    private func startThumbnailPumpIfNeeded() {
        guard thumbnailPumpTask == nil else {
            return
        }

        thumbnailPumpTask = Task { [weak self] in
            await self?.drainThumbnailQueue()
        }
    }

    private func drainThumbnailQueue() async {
        while !Task.isCancelled {
            let batch: [CameraAsset] = await MainActor.run {
                guard !thumbnailQueue.isEmpty else {
                    thumbnailPumpTask = nil
                    return []
                }
                let count = min(3, thumbnailQueue.count)
                let next = Array(thumbnailQueue.prefix(count))
                thumbnailQueue.removeFirst(count)
                return next
            }

            guard !batch.isEmpty else {
                return
            }

            await withTaskGroup(of: Void.self) { group in
                for asset in batch {
                    group.addTask {
                        let image = await ThumbnailLoader.loadThumbnail(for: asset)
                        await MainActor.run {
                            if let image {
                                self.thumbnailCache[asset.id] = image
                            }
                            self.queuedThumbnailIDs.remove(asset.id)
                        }
                    }
                }
            }
        }
    }

    private func reconcileDownloadStates() {
        for asset in assets {
            if FileManager.default.fileExists(atPath: localDestinationURL(for: asset).path) {
                downloadStates[asset.id] = .completed
            } else if FileManager.default.fileExists(atPath: partialURL(for: asset).path) {
                downloadStates[asset.id] = .paused
            } else if downloadStates[asset.id] != .downloading {
                downloadStates[asset.id] = .idle
            }
        }
    }

    private func appendLog(_ message: String) {
        logMessages.append(message)
        if logMessages.count > 200 {
            logMessages.removeFirst(logMessages.count - 200)
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    nonisolated static func formatBytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: value)
    }
}

struct GridLayout {
    let columns: Int
    let itemWidth: CGFloat
    let thumbnailHeight: CGFloat
    let cardHeight: CGFloat
    let spacing: CGFloat
}

private enum ThumbnailLoader {
    nonisolated static func loadThumbnail(for asset: CameraAsset) async -> NSImage? {
        if let cached = loadFromDiskCache(for: asset) {
            return cached
        }
        switch asset.kind {
        case .image:
            guard let url = asset.imageURL else {
                return nil
            }
            let image = await loadDownsampledImage(from: url, maxPixelSize: 360)
            saveToDiskCache(image, for: asset)
            return image
        case .video:
            guard let url = asset.lrvURL ?? asset.mp4URL else {
                return nil
            }
            let image = await loadVideoThumbnail(from: url, maxPixelSize: 320)
            saveToDiskCache(image, for: asset)
            return image
        }
    }

    nonisolated private static func loadDownsampledImage(from url: URL, maxPixelSize: Int) async -> NSImage? {
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode >= 400 {
                return nil
            }
            return downsampledImage(from: data, maxPixelSize: maxPixelSize)
        } catch {
            return nil
        }
    }

    nonisolated private static func loadVideoThumbnail(from url: URL, maxPixelSize: Int) async -> NSImage? {
        do {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let imageRef = try generator.copyCGImage(at: .zero, actualTime: nil)
            return NSImage(cgImage: imageRef, size: NSSize(width: imageRef.width, height: imageRef.height))
        } catch {
            return nil
        }
    }

    nonisolated private static func downsampledImage(from data: Data, maxPixelSize: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return nil
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    nonisolated private static func cacheDirectory() -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("Insta360Helper", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    nonisolated private static func cacheURL(for asset: CameraAsset) -> URL? {
        guard let directory = cacheDirectory() else {
            return nil
        }
        return directory.appendingPathComponent(asset.id).appendingPathExtension("jpg")
    }

    nonisolated private static func loadFromDiskCache(for asset: CameraAsset) -> NSImage? {
        guard let url = cacheURL(for: asset) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    nonisolated private static func saveToDiskCache(_ image: NSImage?, for asset: CameraAsset) {
        guard let image, let url = cacheURL(for: asset),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            return
        }
        try? jpegData.write(to: url, options: [.atomic])
    }
}
