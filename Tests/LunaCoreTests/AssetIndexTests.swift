import Foundation
import Testing
@testable import LunaCore

struct AssetIndexTests {
    @Test
    func parseIndexExtractsMp4AndLrvEntries() {
        let html = """
        <html><body>
        <a href="VID_20260614_121357_007.mp4">VID_20260614_121357_007.mp4</a> 14-Jun-2026 12:13 11M
        <a href="VID_20260614_121357_007.lrv">VID_20260614_121357_007.lrv</a> 14-Jun-2026 12:13 2.5M
        <a href="../">../</a>
        </body></html>
        """

        let files = LunaDirectoryParser.parseIndex(
            html: html,
            baseURL: URL(string: "http://192.168.42.1/storage_internal/DCIM/Camera01/")!
        )

        #expect(files.count == 2)
        #expect(files[0].type == .mp4)
        #expect(files[1].type == .lrv)
        #expect(files[0].url.absoluteString == "http://192.168.42.1/storage_internal/DCIM/Camera01/VID_20260614_121357_007.mp4")
        #expect(files[0].sizeBytes == 11 * 1024 * 1024)
    }

    @Test
    func assetIndexGroupsMp4AndLrvIntoSingleAsset() {
        let mp4 = RemoteMediaFile(
            name: "VID_1.mp4",
            url: URL(string: "http://127.0.0.1/VID_1.mp4")!,
            createdAt: Date(timeIntervalSince1970: 10),
            sizeBytes: 1024,
            type: .mp4
        )
        let lrv = RemoteMediaFile(
            name: "VID_1.lrv",
            url: URL(string: "http://127.0.0.1/VID_1.lrv")!,
            createdAt: Date(timeIntervalSince1970: 10),
            sizeBytes: 256,
            type: .lrv
        )

        let assets = AssetIndex.build(from: [mp4, lrv])

        #expect(assets.count == 1)
        #expect(assets[0].displayName == "VID_1")
        #expect(assets[0].defaultPreviewSource == .mp4)
        #expect(assets[0].preferredDownloadSource == .mp4)
        #expect(assets[0].isVisibleInApp)
    }

    @Test
    func pureLrvAssetIsNotVisibleInApp() {
        let lrv = RemoteMediaFile(
            name: "VID_2.lrv",
            url: URL(string: "http://127.0.0.1/VID_2.lrv")!,
            createdAt: Date(timeIntervalSince1970: 10),
            sizeBytes: 256,
            type: .lrv
        )

        let assets = AssetIndex.build(from: [lrv])

        #expect(assets.count == 1)
        #expect(assets[0].kind == .video)
        #expect(!assets[0].isVisibleInApp)
    }

    @Test
    func jpgAssetIsVisibleInApp() {
        let jpg = RemoteMediaFile(
            name: "IMG_1.jpg",
            url: URL(string: "http://127.0.0.1/IMG_1.jpg")!,
            createdAt: Date(timeIntervalSince1970: 10),
            sizeBytes: 256,
            type: .jpg
        )

        let assets = AssetIndex.build(from: [jpg])

        #expect(assets.count == 1)
        #expect(assets[0].kind == .image)
        #expect(assets[0].isVisibleInApp)
    }

    @Test
    func mixedAssetIndexKeepsVisibleAssetsInDisplayOrder() {
        let files: [RemoteMediaFile] = [
            RemoteMediaFile(
                name: "VID_1.lrv",
                url: URL(string: "http://127.0.0.1/VID_1.lrv")!,
                createdAt: nil,
                sizeBytes: nil,
                type: .lrv
            ),
            RemoteMediaFile(
                name: "IMG_2.jpg",
                url: URL(string: "http://127.0.0.1/IMG_2.jpg")!,
                createdAt: nil,
                sizeBytes: nil,
                type: .jpg
            ),
            RemoteMediaFile(
                name: "VID_3.mp4",
                url: URL(string: "http://127.0.0.1/VID_3.mp4")!,
                createdAt: nil,
                sizeBytes: nil,
                type: .mp4
            ),
        ]

        let assets = AssetIndex.build(from: files)

        #expect(assets.count == 3)
        #expect(assets[0].displayName == "IMG_2")
        #expect(assets[1].displayName == "VID_1")
        #expect(assets[2].displayName == "VID_3")
    }
}
