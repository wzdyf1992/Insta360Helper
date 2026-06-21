import AppKit
import Foundation
import Testing
@testable import LunaCore
@testable import LunaHelperApp

@MainActor
struct AppViewModelTests {
    @Test
    func gridLayoutUsesRequestedTileWidth() {
        let viewModel = AppViewModel(client: LunaMediaClient(host: "127.0.0.1"))
        viewModel.thumbnailTileWidth = 150

        let smallLayout = viewModel.gridLayout(for: 900)
        viewModel.thumbnailTileWidth = 600
        let largeLayout = viewModel.gridLayout(for: 1600)

        #expect(smallLayout.columns >= 2)
        #expect(largeLayout.itemWidth >= smallLayout.itemWidth)
        #expect(largeLayout.cardHeight > largeLayout.thumbnailHeight)
    }

    @Test
    func toggleLogSectionFlipsExpansionState() {
        let viewModel = AppViewModel(client: LunaMediaClient(host: "127.0.0.1"))
        #expect(viewModel.isLogSectionExpanded)
        viewModel.toggleLogSection()
        #expect(!viewModel.isLogSectionExpanded)
    }

    @Test
    func navigatePreviewMovesToNeighboringVisibleAsset() {
        let viewModel = AppViewModel(client: LunaMediaClient(host: "127.0.0.1"))
        let first = makeAsset(id: "a", name: "A", createdAt: 1)
        let second = makeAsset(id: "b", name: "B", createdAt: 2)
        let third = makeAsset(id: "c", name: "C", createdAt: 3)

        viewModel.assets = [first, second, third]
        viewModel.openPreview(for: second)
        viewModel.handleKeyEvent(Self.keyEvent(keyCode: 123))

        #expect(viewModel.previewAsset?.id == "a")
    }

    private func makeAsset(id: String, name: String, createdAt: TimeInterval) -> CameraAsset {
        CameraAsset(
            id: id,
            displayName: name,
            createdAt: Date(timeIntervalSince1970: createdAt),
            kind: .video,
            mp4URL: URL(string: "http://127.0.0.1/\(name).mp4")!,
            lrvURL: nil,
            imageURL: nil,
            mp4Size: 1,
            lrvSize: nil,
            imageSize: nil
        )
    }

    private static func keyEvent(keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        )!
    }
}
