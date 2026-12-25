import Foundation

/// Screenshots kept for a few days as PNG files in one folder. The file name holds the date and
/// the pixels per point, so there is no separate index that could get out of step.
public struct CaptureHistory: Sendable {
    public struct Item: Identifiable, Equatable, Sendable {
        public let url: URL
        public let date: Date
        public let scale: Double
        public var id: URL { url }
    }

    /// However many days are kept, the folder never holds more than this.
    public static let maximumItems = 200
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    @discardableResult
    public func add(png: Data, scale: Double, date: Date = Date()) throws -> Item {
        let fm = FileManager.default
        // Screenshots are private: only this user may look into the folder.
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded())
        var url: URL
        repeat {
            url = folder.appendingPathComponent("\(milliseconds)@\(scale)x.png")
            milliseconds += 1
        } while fm.fileExists(atPath: url.path)
        try png.write(to: url, options: .atomic)
        return Self.item(url)!
    }

    /// Newest first. Files that weren't written by `add` are ignored.
    public func items() -> [Item] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap(Self.item).sorted { $0.date > $1.date }
    }

    public func remove(_ item: Item) throws { try FileManager.default.removeItem(at: item.url) }

    public func clear() throws { for item in items() { try remove(item) } }

    /// Deletes what is older than `days`, and the oldest beyond `maximumItems`.
    public func prune(days: Int, now: Date = Date()) {
        let limit = now.addingTimeInterval(-Double(max(days, 1)) * 86_400)
        for (index, item) in items().enumerated() where item.date < limit || index >= Self.maximumItems {
            try? remove(item)
        }
    }

    private static func item(_ url: URL) -> Item? {
        guard url.pathExtension == "png" else { return nil }
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "@")
        guard parts.count == 2, let ms = Double(parts[0]), parts[1].hasSuffix("x"),
              let scale = Double(parts[1].dropLast()), scale > 0 else { return nil }
        return Item(url: url, date: Date(timeIntervalSince1970: ms / 1000), scale: scale)
    }
}
