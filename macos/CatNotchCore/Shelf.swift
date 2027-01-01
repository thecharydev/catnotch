import Foundation

/// A file the app keeps: where it was, and a bookmark that follows it if it moves.
/// Plain bookmarks, not security scoped: the app is unsandboxed, so they already find a moved file.
public struct FileRef: Codable, Equatable, Sendable, ExpressibleByStringLiteral {
    public var path: String
    public var bookmark: Data?
    public var pinned: Bool
    public var addedAt: Date?

    public init(path: String, bookmark: Data?, pinned: Bool = false, addedAt: Date? = nil) {
        self.path = path
        self.bookmark = bookmark
        self.pinned = pinned
        self.addedAt = addedAt
    }

    public init(url: URL, pinned: Bool = false, addedAt: Date? = nil) {
        let std = url.standardizedFileURL
        self.init(path: std.path, bookmark: try? std.bookmarkData(), pinned: pinned, addedAt: addedAt)
    }

    public init(stringLiteral path: String) { self.init(path: path, bookmark: nil) }

    /// Old stores keep a bare path string.
    public init(from decoder: Decoder) throws {
        if let path = try? decoder.singleValueContainer().decode(String.self) { self.init(path: path, bookmark: nil); return }
        let c = try decoder.container(keyedBy: Key.self)
        self.init(
            path: try c.decode(String.self, forKey: .path),
            bookmark: try c.decodeIfPresent(Data.self, forKey: .bookmark),
            pinned: try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
            addedAt: try c.decodeIfPresent(Date.self, forKey: .addedAt)
        )
    }

    private enum Key: String, CodingKey { case path, bookmark, pinned, addedAt }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(path, forKey: .path)
        try c.encodeIfPresent(bookmark, forKey: .bookmark)
        if pinned { try c.encode(true, forKey: .pinned) }
        try c.encodeIfPresent(addedAt, forKey: .addedAt)
    }

    public struct Found: Equatable, Sendable {
        public var url: URL
        /// The bookmark should be made again (macOS says it is out of date).
        public var stale: Bool
    }

    /// Where the file is now: the bookmark's answer if it resolves, else the saved path. Nil when the file is gone.
    /// A file in the Trash counts as gone.
    public func resolve() -> Found? {
        let fm = FileManager.default
        if let bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
               fm.fileExists(atPath: url.path), !url.path.contains("/.Trash/") {
                return Found(url: url, stale: stale)
            }
        }
        return fm.fileExists(atPath: path) && !path.contains("/.Trash/") ? Found(url: URL(fileURLWithPath: path), stale: false) : nil
    }

    /// The file's current place, or its saved one when it cannot be found.
    public var url: URL? { resolve()?.url }
}

extension StoreData {
    /// Auto-cleanup age in days for unpinned shelf items (0 = disabled by default).
    public var shelfAutoCleanupDays: Int {
        get {
            if case .number(let n) = settings["shelfAutoCleanupDays"] { return max(0, Int(n)) }
            return 0
        }
        set { settings["shelfAutoCleanupDays"] = .number(Double(max(0, newValue))) }
    }

    /// Whether clipboard-only image captures are monitored for Screenshots.
    public var clipboardScreenshotsEnabled: Bool {
        get {
            if case .bool(let b) = settings["clipboardScreenshotsEnabled"] { return b }
            return true
        }
        set { settings["clipboardScreenshotsEnabled"] = .bool(newValue) }
    }

    /// Maximum number of screenshots shown in history (0 = unlimited).
    public var screenshotHistoryLimit: Int {
        get {
            if case .number(let n) = settings["screenshotHistoryLimit"] { return max(0, Int(n)) }
            return 0
        }
        set { settings["screenshotHistoryLimit"] = .number(Double(max(0, newValue))) }
    }

    /// Paths of pinned screenshots (preserved across restarts and cleanup).
    public var pinnedScreenshots: [String] {
        get {
            guard case .array(let items) = settings["pinnedScreenshots"] else { return [] }
            return items.compactMap { if case .string(let s) = $0 { s } else { nil } }
        }
        set { settings["pinnedScreenshots"] = .array(newValue.map { .string($0) }) }
    }

    /// Puts files at the end of the shelf. One already there (by standardized path or resolved path) is not added again.
    public mutating func addToShelf(_ urls: [URL], now: Date = Date()) {
        var existingPaths = Set(shelf.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        for item in shelf {
            if let resolved = item.resolve()?.url.standardizedFileURL.path {
                existingPaths.insert(resolved)
            }
        }
        for url in urls {
            let std = url.standardizedFileURL
            guard !existingPaths.contains(std.path) else { continue }
            existingPaths.insert(std.path)
            shelf.append(FileRef(url: std, pinned: false, addedAt: now))
        }
    }

    public mutating func removeFromShelf(path: String) { shelf.removeAll { $0.path == path } }

    public mutating func removeFromShelf(paths: [String]) {
        let drop = Set(paths)
        shelf.removeAll { drop.contains($0.path) }
    }

    /// Removes all unpinned items from the shelf without touching files on disk.
    public mutating func removeUnpinnedFromShelf() {
        shelf.removeAll { !$0.pinned }
    }

    /// Sets pinned state for matching shelf items and keeps pinned items grouped at the front.
    public mutating func setPinnedShelf(paths: [String], pinned: Bool) {
        let targets = Set(paths)
        for i in shelf.indices where targets.contains(shelf[i].path) {
            shelf[i].pinned = pinned
        }
        let pinnedItems = shelf.filter(\.pinned)
        let unpinnedItems = shelf.filter { !$0.pinned }
        shelf = pinnedItems + unpinnedItems
    }

    /// Moves a single shelf item (`sourcePath`) to the position of `targetPath`. Pinned items stay in front.
    public mutating func moveShelfItem(from sourcePath: String, to targetPath: String) {
        guard sourcePath != targetPath,
              let fromIndex = shelf.firstIndex(where: { $0.path == sourcePath }),
              let toIndex = shelf.firstIndex(where: { $0.path == targetPath }) else { return }
        let item = shelf.remove(at: fromIndex)
        shelf.insert(item, at: toIndex)
        shelf = shelf.filter(\.pinned) + shelf.filter { !$0.pinned }
    }

    /// Removes unpinned items older than `olderThan` seconds. Never touches original files on disk.
    public mutating func cleanupShelf(olderThan interval: TimeInterval, now: Date = Date()) {
        guard interval > 0 else { return }
        let cutoff = now.addingTimeInterval(-interval)
        shelf.removeAll { ref in
            guard !ref.pinned, let addedAt = ref.addedAt else { return false }
            return addedAt < cutoff
        }
    }

    /// Follows moved files (the path becomes the new one) and bookmarks the ones that have none, such as paths
    /// from the old store. Preserves `pinned` and `addedAt`. A file that cannot be found stays, so it comes back if the disk does.
    public mutating func refreshShelf() {
        for i in shelf.indices {
            guard let found = shelf[i].resolve() else { continue }
            if found.url.path != shelf[i].path || found.stale || shelf[i].bookmark == nil {
                shelf[i] = FileRef(url: found.url, pinned: shelf[i].pinned, addedAt: shelf[i].addedAt)
            }
        }
    }
}

extension CatNotchStore {
    public func addToShelf(_ urls: [URL]) { update { $0.addToShelf(urls) } }
    public func removeFromShelf(path: String) { update { $0.removeFromShelf(path: path) } }
    public func removeFromShelf(paths: [String]) { update { $0.removeFromShelf(paths: paths) } }
    public func removeUnpinnedFromShelf() { update { $0.removeUnpinnedFromShelf() } }
    public func setPinnedShelf(paths: [String], pinned: Bool) { update { $0.setPinnedShelf(paths: paths, pinned: pinned) } }
    public func moveShelfItem(from sourcePath: String, to targetPath: String) { update { $0.moveShelfItem(from: sourcePath, to: targetPath) } }
    public func cleanupShelfIfNeeded(now: Date = Date()) {
        let days = data.shelfAutoCleanupDays
        guard days > 0 else { return }
        update { $0.cleanupShelf(olderThan: TimeInterval(days) * 86_400, now: now) }
    }
    public func refreshShelf() { update { $0.refreshShelf() } }
    public func setPhoto(_ url: URL?) { update { $0.photo = url.map { FileRef(url: $0) } } }
}
