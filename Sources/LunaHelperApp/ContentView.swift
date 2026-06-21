import AVKit
import AppKit
import LunaCore
import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()

    var body: some View {
        VStack(spacing: 16) {
            header
            gridSection
            logSection
        }
        .padding(20)
        .frame(minWidth: 1080, minHeight: 760)
        .background(
            KeyCaptureView { event in
                viewModel.handleKeyEvent(event)
            }
            .frame(width: 0, height: 0)
        )
        .sheet(isPresented: Binding(
            get: { viewModel.isPreviewPresented },
            set: { visible in
                if !visible {
                    viewModel.closePreview()
                }
            }
        )) {
            PreviewSheet(viewModel: viewModel)
        }
        .onAppear {
            viewModel.connectAndLoad()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 12, height: 12)
                Text(viewModel.connectionMessage)
                    .font(.headline)
                Spacer()
                Button("连接 / 刷新") {
                    viewModel.connectAndLoad()
                }
                .keyboardShortcut("r", modifiers: [.command])
                Button("断开") {
                    viewModel.disconnect()
                }
                .disabled(viewModel.connectionState == .disconnected)
            }

            HStack(spacing: 12) {
                Text("下载目录")
                    .font(.subheadline.weight(.medium))
                Text(viewModel.downloadFolderURL.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("选择目录") {
                    viewModel.chooseFolder()
                }
                Button("批量下载") {
                    viewModel.startDownloadSelected()
                }
                .disabled(viewModel.selectedAssets.isEmpty || viewModel.isDownloading)
                if viewModel.isDownloading {
                    Button("取消下载") {
                        viewModel.cancelDownload()
                    }
                }
            }

            HStack(spacing: 12) {
                Text("缩略图大小")
                    .font(.subheadline.weight(.medium))
                Slider(value: $viewModel.thumbnailTileWidth, in: 150...600, step: 10)
                    .frame(width: 220)
                Text("\(Int(viewModel.thumbnailTileWidth))")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("重置") {
                    viewModel.thumbnailTileWidth = 300
                }
            }

            if let error = viewModel.lastErrorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }
    }

    private var gridSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("可按住 command 键多选，批量下载。")
                .font(.headline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            GeometryReader { proxy in
                let layout = viewModel.gridLayout(for: proxy.size.width)
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(layout.itemWidth), spacing: layout.spacing), count: layout.columns),
                        spacing: layout.spacing
                    ) {
                        ForEach(viewModel.displayedAssets) { asset in
                            AssetTile(
                                asset: asset,
                                thumbnailImage: viewModel.thumbnailImage(for: asset),
                                thumbnailLabel: viewModel.thumbnailText(for: asset),
                                isSelected: viewModel.isSelected(asset),
                                downloadState: viewModel.downloadState(for: asset),
                                itemWidth: layout.itemWidth,
                                thumbnailHeight: layout.thumbnailHeight,
                                cardHeight: layout.cardHeight,
                                selectionAction: { viewModel.handleAssetClick(asset, modifiers: NSEvent.modifierFlags) },
                                previewAction: { viewModel.openPreview(for: asset) },
                                downloadAction: { viewModel.startDownload(for: asset) }
                            )
                            .onAppear {
                                viewModel.requestThumbnailIfNeeded(for: asset)
                            }
                        }
                        if viewModel.hasMoreAssets {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 20)
                                .onAppear {
                                    viewModel.loadMoreAssetsIfNeeded()
                                }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("日志")
                    .font(.headline)
                Spacer()
                Button(viewModel.isLogSectionExpanded ? "隐藏" : "展开") {
                    viewModel.toggleLogSection()
                }
            }

            if viewModel.isLogSectionExpanded {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(viewModel.logMessages.enumerated()), id: \.offset) { _, message in
                            Text(message)
                                .font(.system(size: 12, weight: .regular, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 180)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(nsColor: .windowBackgroundColor).opacity(0.75))
                )
            }
        }
    }

    private var statusColor: Color {
        switch viewModel.connectionState {
        case .authorized:
            return .green
        case .connecting:
            return .yellow
        case .failed:
            return .red
        case .disconnected:
            return .gray
        }
    }
}

private struct AssetTile: View {
    let asset: CameraAsset
    let thumbnailImage: NSImage?
    let thumbnailLabel: String
    let isSelected: Bool
    let downloadState: DownloadState
    let itemWidth: CGFloat
    let thumbnailHeight: CGFloat
    let cardHeight: CGFloat
    let selectionAction: () -> Void
    let previewAction: () -> Void
    let downloadAction: () -> Void

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16)

        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                thumbnail
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(8)
            }
            .frame(width: itemWidth, height: thumbnailHeight)
            .clipShape(RoundedRectangle(cornerRadius: 14))

            Text(asset.displayName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Text(asset.createdAt.map(Self.formatDate) ?? "-")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text(downloadText(downloadState))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("预览") { previewAction() }
                    .buttonStyle(.borderless)
                Button("下载") { downloadAction() }
                    .buttonStyle(.borderless)
            }
        }
        .padding(10)
        .frame(width: itemWidth, height: cardHeight, alignment: .topLeading)
        .background(
            cardShape
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color(nsColor: .windowBackgroundColor).opacity(0.85))
        )
        .overlay(
            cardShape
                .stroke(isSelected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1.5)
        )
        .contentShape(cardShape)
        .onTapGesture {
            selectionAction()
        }
        .onTapGesture(count: 2) {
            previewAction()
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(nsColor: .controlBackgroundColor),
                            Color(nsColor: .textBackgroundColor),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let image = thumbnailImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: itemWidth, height: thumbnailHeight)
                    .clipped()
            } else {
                VStack(spacing: 6) {
                    Image(systemName: asset.kind == .image ? "photo" : "video")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(thumbnailLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: itemWidth, height: thumbnailHeight)
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if asset.kind == .video {
                Image(systemName: "play.fill")
                    .font(.caption2.weight(.bold))
                    .padding(6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
    }

    private func downloadText(_ state: DownloadState) -> String {
        switch state {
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

    private static func formatDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

private struct PreviewSheet: View {
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let asset = viewModel.previewAsset {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(asset.displayName)
                            .font(.title3.weight(.semibold))
                        Text("按空格也可以打开预览。")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("关闭") {
                        viewModel.closePreview()
                    }
                }

                if asset.kind == .image {
                    ImagePreview(url: asset.previewURL)
                        .frame(minWidth: 880, minHeight: 520)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    PlayerContainer(player: viewModel.player)
                        .frame(minWidth: 880, minHeight: 520)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            } else {
                Text("没有正在预览的素材。")
            }
        }
        .padding(20)
        .frame(minWidth: 960, minHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            PreviewKeyCaptureView { event in
                viewModel.handleKeyEvent(event)
            }
            .frame(width: 0, height: 0)
        )
    }
}

private struct PlayerContainer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.player = player
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        nsView.player = player
    }
}

private struct KeyCaptureView: NSViewRepresentable {
    let handler: (NSEvent) -> Void

    func makeNSView(context: Context) -> KeyCaptureNSView {
        let view = KeyCaptureNSView()
        view.handler = handler
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: KeyCaptureNSView, context: Context) {
        nsView.handler = handler
    }
}

private struct PreviewKeyCaptureView: NSViewRepresentable {
    let handler: (NSEvent) -> Void

    func makeNSView(context: Context) -> PreviewKeyCaptureNSView {
        let view = PreviewKeyCaptureNSView()
        view.handler = handler
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: PreviewKeyCaptureNSView, context: Context) {
        nsView.handler = handler
        DispatchQueue.main.async {
            nsView.window?.makeFirstResponder(nsView)
        }
    }
}

private struct ImagePreview: View {
    let url: URL?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color(nsColor: .windowBackgroundColor))
            if let url, let image = NSImage(contentsOf: url) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("无法预览图片")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private final class KeyCaptureNSView: NSView {
    var handler: ((NSEvent) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        handler?(event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}

private final class PreviewKeyCaptureNSView: NSView {
    var handler: ((NSEvent) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        handler?(event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }
}
