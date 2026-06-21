import Foundation

public actor DownloadManager {
    private let session: URLSession
    private let fileManager: FileManager

    public init(session: URLSession = .shared, fileManager: FileManager = .default) {
        self.session = session
        self.fileManager = fileManager
    }

    public func download(
        asset: CameraAsset,
        destination: URL,
        progress: @escaping @Sendable (DownloadProgress) -> Void = { _ in }
    ) async throws -> URL {
        guard let remoteURL = asset.downloadURL else {
            throw LunaClientError.noDownloadSource
        }

        let fileName = remoteURL.lastPathComponent

        let destinationURL = destination.appendingPathComponent(fileName)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        let partialURL = Self.partialURL(for: destinationURL)
        let displayTotal = asset.downloadSize

        if fileManager.fileExists(atPath: destinationURL.path), !fileManager.fileExists(atPath: partialURL.path) {
            let size = fileSize(at: destinationURL)
            progress(DownloadProgress(fileName: fileName, downloadedBytes: size, totalBytes: size, bytesPerSecond: 0))
            return destinationURL
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: partialURL)
            try fileManager.moveItem(at: destinationURL, to: partialURL)
        }

        var existingBytes = fileSize(at: partialURL)
        var exactTotal: Int64? = nil
        var progressTotal = displayTotal

        if existingBytes > 0 {
            exactTotal = try await probeExactTotal(for: remoteURL)
            if let exactTotal {
                progressTotal = exactTotal
                if existingBytes >= exactTotal {
                    try finalizePartial(at: partialURL, to: destinationURL)
                    progress(DownloadProgress(fileName: fileName, downloadedBytes: exactTotal, totalBytes: exactTotal, bytesPerSecond: 0))
                    return destinationURL
                }
            }
        }

        var request = URLRequest(url: remoteURL)
        request.setValue("Insta360 Luna Helper/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }

        let (stream, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LunaClientError.invalidResponse
        }

        if existingBytes > 0, httpResponse.statusCode == 416 {
            let total = Self.parseContentRangeTotal(httpResponse.value(forHTTPHeaderField: "Content-Range")) ?? exactTotal
            if let total, existingBytes >= total {
                try finalizePartial(at: partialURL, to: destinationURL)
                progress(DownloadProgress(fileName: fileName, downloadedBytes: total, totalBytes: total, bytesPerSecond: 0))
                return destinationURL
            }
            try? fileManager.removeItem(at: partialURL)
            existingBytes = 0
            return try await restartDownload(
                remoteURL: remoteURL,
                fileName: fileName,
                destinationURL: destinationURL,
                partialURL: partialURL,
                displayTotal: displayTotal,
                progress: progress
            )
        }

        if existingBytes > 0, httpResponse.statusCode == 200 {
            try? fileManager.removeItem(at: partialURL)
            existingBytes = 0
        } else if existingBytes > 0, httpResponse.statusCode != 206 {
            throw LunaClientError.unexpectedStatusCode(httpResponse.statusCode)
        }

        exactTotal = Self.exactTotal(from: httpResponse, existing: existingBytes)
        if let exactTotal {
            progressTotal = exactTotal
        }

        return try await writeDownload(
            stream: stream,
            fileName: fileName,
            destinationURL: destinationURL,
            partialURL: partialURL,
            existingBytes: existingBytes,
            totalBytes: progressTotal,
            exactTotal: exactTotal,
            progress: progress
        )
    }

    private func restartDownload(
        remoteURL: URL,
        fileName: String,
        destinationURL: URL,
        partialURL: URL,
        displayTotal: Int64?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        var request = URLRequest(url: remoteURL)
        request.setValue("Insta360 Luna Helper/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (stream, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw LunaClientError.invalidResponse
        }
        let exactTotal = Self.exactTotal(from: httpResponse, existing: 0)
        return try await writeDownload(
            stream: stream,
            fileName: fileName,
            destinationURL: destinationURL,
            partialURL: partialURL,
            existingBytes: 0,
            totalBytes: exactTotal ?? displayTotal,
            exactTotal: exactTotal,
            progress: progress
        )
    }

    private func writeDownload(
        stream: URLSession.AsyncBytes,
        fileName: String,
        destinationURL: URL,
        partialURL: URL,
        existingBytes: Int64,
        totalBytes: Int64?,
        exactTotal: Int64?,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) async throws -> URL {
        if !fileManager.fileExists(atPath: partialURL.path) {
            fileManager.createFile(atPath: partialURL.path, contents: nil)
        }

        let handle = try FileHandle(forWritingTo: partialURL)
        if existingBytes == 0 {
            try handle.truncate(atOffset: 0)
        } else {
            try handle.seekToEnd()
            progress(DownloadProgress(fileName: fileName, downloadedBytes: existingBytes, totalBytes: totalBytes, bytesPerSecond: 0))
        }

        var downloadedBytes = existingBytes
        let startedAt = ContinuousClock.now
        var lastProgressAt = startedAt
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)

        defer {
            try? handle.close()
        }

        do {
            for try await byte in stream {
                try Task.checkCancellation()
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    downloadedBytes += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    emitProgressIfNeeded(
                        fileName: fileName,
                        downloadedBytes: downloadedBytes,
                        existingBytes: existingBytes,
                        totalBytes: totalBytes,
                        startedAt: startedAt,
                        lastProgressAt: &lastProgressAt,
                        progress: progress
                    )
                }
            }
        } catch {
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
            }
            throw error
        }

        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
            downloadedBytes += Int64(buffer.count)
        }

        if let exactTotal, downloadedBytes < exactTotal {
            throw LunaClientError.incompleteDownload(expected: exactTotal, actual: downloadedBytes)
        }

        let elapsed = Self.durationSeconds(startedAt.duration(to: ContinuousClock.now))
        let bytesPerSecond = elapsed > 0 ? Double(downloadedBytes - existingBytes) / elapsed : 0
        progress(DownloadProgress(fileName: fileName, downloadedBytes: downloadedBytes, totalBytes: totalBytes, bytesPerSecond: bytesPerSecond))
        try finalizePartial(at: partialURL, to: destinationURL)
        return destinationURL
    }

    private func emitProgressIfNeeded(
        fileName: String,
        downloadedBytes: Int64,
        existingBytes: Int64,
        totalBytes: Int64?,
        startedAt: ContinuousClock.Instant,
        lastProgressAt: inout ContinuousClock.Instant,
        progress: @escaping @Sendable (DownloadProgress) -> Void
    ) {
        let now = ContinuousClock.now
        guard lastProgressAt.duration(to: now) >= .milliseconds(100) else {
            return
        }
        lastProgressAt = now
        let elapsed = Self.durationSeconds(startedAt.duration(to: now))
        let bytesPerSecond = elapsed > 0 ? Double(downloadedBytes - existingBytes) / elapsed : 0
        progress(DownloadProgress(fileName: fileName, downloadedBytes: downloadedBytes, totalBytes: totalBytes, bytesPerSecond: bytesPerSecond))
    }

    private func finalizePartial(at partialURL: URL, to destinationURL: URL) throws {
        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: partialURL, to: destinationURL)
    }

    private func fileSize(at url: URL) -> Int64 {
        (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func probeExactTotal(for url: URL) async throws -> Int64? {
        var request = URLRequest(url: url)
        request.setValue("Insta360 Luna Helper/0.1", forHTTPHeaderField: "User-Agent")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            return nil
        }
        return Self.exactTotal(from: httpResponse, existing: 0)
    }

    private static func partialURL(for destinationURL: URL) -> URL {
        destinationURL.deletingPathExtension()
            .appendingPathExtension(destinationURL.pathExtension + ".part")
    }

    private static func exactTotal(from response: HTTPURLResponse, existing: Int64) -> Int64? {
        if let contentRangeTotal = parseContentRangeTotal(response.value(forHTTPHeaderField: "Content-Range")) {
            return contentRangeTotal
        }
        guard let contentLength = response.value(forHTTPHeaderField: "Content-Length").flatMap(Int64.init) else {
            return nil
        }
        if response.statusCode == 206 {
            return existing + contentLength
        }
        return contentLength
    }

    private static func parseContentRangeTotal(_ value: String?) -> Int64? {
        guard let value else {
            return nil
        }
        let pattern = #"bytes\s+(?:\d+-\d+|\*)/(?<total>\d+)"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..<value.endIndex, in: value)),
            let totalRange = Range(match.range(withName: "total"), in: value)
        else {
            return nil
        }
        return Int64(value[totalRange])
    }

    private static func durationSeconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + (Double(components.attoseconds) / 1_000_000_000_000_000_000)
    }
}
