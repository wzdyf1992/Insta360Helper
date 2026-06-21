import Foundation

public enum LunaDirectoryParser {
    private static let indexPattern = #"<a href="(?<href>[^"]+)">(?<name>[^<]+)</a>\s+(?<date>\d{2}-[A-Za-z]{3}-\d{4})\s+(?<time>\d{2}:\d{2})\s+(?<size>\S+)"#
    private static let indexRegex = try! NSRegularExpression(pattern: indexPattern, options: [.caseInsensitive])
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd-MMM-yyyy HH:mm"
        return formatter
    }()

    public static func parseIndex(html: String, baseURL: URL) -> [RemoteMediaFile] {
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        return indexRegex.matches(in: html, options: [], range: nsRange).compactMap { match in
            func captured(_ name: String) -> String? {
                guard let range = Range(match.range(withName: name), in: html) else {
                    return nil
                }
                return String(html[range])
            }

            guard
                let href = captured("href"),
                let name = captured("name"),
                name != "../",
                href != "../",
                let type = fileType(for: name)
            else {
                return nil
            }

            let dateString = [captured("date"), captured("time")]
                .compactMap { $0 }
                .joined(separator: " ")
            let createdAt = dateFormatter.date(from: dateString)
            let fileURL = URL(string: href, relativeTo: baseURL)?.absoluteURL ?? baseURL.appendingPathComponent(href)

            return RemoteMediaFile(
                name: name,
                url: fileURL,
                createdAt: createdAt,
                sizeBytes: parseSize(captured("size") ?? ""),
                type: type
            )
        }
    }

    public static func parseSize(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?<number>\d+(?:\.\d+)?)(?<unit>[KMG])?$"#
        guard
            let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)),
            let numberRange = Range(match.range(withName: "number"), in: trimmed)
        else {
            return nil
        }

        let number = Double(trimmed[numberRange]) ?? 0
        let unit: Character? = {
            guard let range = Range(match.range(withName: "unit"), in: trimmed) else {
                return nil
            }
            return trimmed[range].uppercased().first
        }()

        let multiplier: Double
        switch unit {
        case "K":
            multiplier = 1024
        case "M":
            multiplier = 1024 * 1024
        case "G":
            multiplier = 1024 * 1024 * 1024
        default:
            multiplier = 1
        }

        return Int64(number * multiplier)
    }

    private static func fileType(for name: String) -> LunaFileType? {
        let suffix = URL(fileURLWithPath: name).pathExtension.lowercased()
        switch suffix {
        case "mp4":
            return .mp4
        case "lrv":
            return .lrv
        case "jpg", "jpeg":
            return .jpg
        default:
            return nil
        }
    }
}

public enum AssetIndex {
    public static func build(from files: [RemoteMediaFile]) -> [CameraAsset] {
        let grouped = Dictionary(grouping: files) { $0.stem.lowercased() }
        return grouped.keys.sorted().compactMap { key in
            let group = grouped[key] ?? []
            guard !group.isEmpty else {
                return nil
            }

            let sorted = group.sorted {
                ($0.createdAt ?? .distantPast, $0.name) < ($1.createdAt ?? .distantPast, $1.name)
            }
            let sample = sorted[0]
            let mp4 = group.first(where: { $0.type == .mp4 })
            let lrv = group.first(where: { $0.type == .lrv })
            let image = group.first(where: { $0.type == .jpg })
            let kind: CameraAssetKind = image != nil && mp4 == nil ? .image : .video

            return CameraAsset(
                id: key,
                displayName: sample.stem,
                createdAt: group.compactMap(\.createdAt).sorted().first,
                kind: kind,
                mp4URL: mp4?.url,
                lrvURL: lrv?.url,
                imageURL: image?.url,
                mp4Size: mp4?.sizeBytes,
                lrvSize: lrv?.sizeBytes,
                imageSize: image?.sizeBytes
            )
        }
    }
}
