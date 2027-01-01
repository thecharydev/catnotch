import CoreGraphics
import Foundation

/// Where macOS saves screenshots, and which files in there are the latest.
public enum Screenshots {
    /// The folder set in `com.apple.screencapture` (`~` allowed), else the Desktop.
    public static func folder(location: String?, home: URL) -> URL {
        let set = location?.trimmingCharacters(in: .whitespaces) ?? ""
        if set.isEmpty { return home.appendingPathComponent("Desktop") }
        if set == "~" { return home }
        if set.hasPrefix("~/") { return home.appendingPathComponent(String(set.dropFirst(2))) }
        return URL(fileURLWithPath: set)
    }

    /// True when `folder` is there but we may not list it: macOS privacy (Desktop, Documents, a volume)
    /// said no, or its permissions do. A missing folder is not blocked, it just has nothing to show.
    public static func isBlocked(_ folder: URL) -> Bool {
        do { _ = try FileManager.default.contentsOfDirectory(atPath: folder.path); return false }
        catch { return (error as? CocoaError)?.code == .fileReadNoPermission }
    }

    /// The macOS privacy services (`tccutil` names) that guard `folder`. Resetting them lets macOS ask again.
    /// Empty when no privacy service guards it (then only its permissions can block it).
    public static func privacyServices(for folder: URL, home: URL) -> [String] {
        let path = folder.standardizedFileURL.path
        func inside(_ base: String) -> Bool { path == base || path.hasPrefix(base + "/") }
        for (name, service) in [("Desktop", "SystemPolicyDesktopFolder"), ("Documents", "SystemPolicyDocumentsFolder"),
                                ("Downloads", "SystemPolicyDownloadsFolder")]
        where inside(home.appendingPathComponent(name).path) { return [service] }
        // A volume can be a disk or a share; we cannot tell which from the path, so both.
        return inside("/Volumes") ? ["SystemPolicyRemovableVolumes", "SystemPolicyNetworkVolumes"] : []
    }

    /// True when the clipboard holds a bare image, as a screenshot saved to the clipboard does. An image copied
    /// from a file, a page or a document also carries a file URL, a link, text or HTML, so it does not count.
    /// ponytail: a heuristic; macOS marks no clipboard capture, so a bare image copied from an editor counts too.
    public static func isClipboardCapture(types: [String]) -> Bool {
        let image = ["public.png", "public.tiff"]
        let other = ["public.file-url", "public.url", "public.html", "public.utf8-plain-text", "public.rtf"]
        return types.contains { image.contains($0) } && !types.contains { other.contains($0) }
    }

    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg"]
    public static let videoExtensions: Set<String> = ["mov", "mp4"]
    public static let captureExtensions: Set<String> = imageExtensions.union(videoExtensions)

    public static func isVideo(_ url: URL) -> Bool {
        videoExtensions.contains(url.pathExtension.lowercased())
    }

    public static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// The `limit` newest screenshot and screen-recording files in `folder` that `isCapture` accepts, newest first (every one by default).
    public static func newest(in folder: URL, limit: Int = .max, isCapture: (URL) -> Bool) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        let captures = files.filter { captureExtensions.contains($0.pathExtension.lowercased()) }
            .map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var found: [URL] = []
        for (url, _) in captures where found.count < limit && isCapture(url) { found.append(url) }
        return found
    }

    /// The `count` newest images in `folder`, newest first, preserving any `pinned` paths. Older unpinned copies are deleted:
    /// Clipboard captures are CatNotch's own copies, and with every screenshot on the card none would ever fall off by itself.
    public static func keepNewest(in folder: URL, count: Int, pinned: Set<String> = []) -> [URL] {
        let all = newest(in: folder) { _ in true }
        var kept: [URL] = []
        var unpinnedCount = 0
        for url in all {
            if pinned.contains(url.standardizedFileURL.path) {
                kept.append(url)
            } else if unpinnedCount < count {
                kept.append(url)
                unpinnedCount += 1
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        return kept
    }

    /// Applies a configurable history limit while ensuring pinned items always survive.
    /// `limit <= 0` means unlimited.
    public static func applyHistoryLimit(_ items: [URL], limit: Int, pinned: Set<String>) -> [URL] {
        guard limit > 0 else { return items }
        var result: [URL] = []
        var unpinnedIncluded = 0
        let pinnedCount = items.filter { pinned.contains($0.standardizedFileURL.path) }.count
        let allowedUnpinned = max(0, limit - pinnedCount)
        for url in items {
            if pinned.contains(url.standardizedFileURL.path) {
                result.append(url)
            } else if unpinnedIncluded < allowedUnpinned {
                result.append(url)
                unpinnedIncluded += 1
            }
        }
        return result
    }

    /// The tiles a selection box touches, from each tile's frame in the box's coordinates.
    public static func touched<ID: Hashable>(by box: CGRect, frames: [ID: CGRect]) -> Set<ID> {
        Set(frames.filter { $0.value.intersects(box) }.keys)
    }
}

/// Where a card's scrolling tiles sit: the content's origin in the card, and the part of the content in view.
public struct TileScroll: Equatable, Sendable {
    public var origin: CGPoint
    public var visible: CGRect

    public init(origin: CGPoint = .zero, visible: CGRect = .zero) { self.origin = origin; self.visible = visible }
}

/// A selection box being dragged. Its start stays on the content, so it keeps its place as the tiles scroll under it.
public struct SelectionBox: Equatable, Sendable {
    /// The pointer, in the card.
    public var pointer: CGPoint
    private let pressed: CGPoint // in the card
    private let start: CGPoint // on the content
    private let seen: CGRect // what was in view at the press: a press on the header must not reach tiles scrolled under it

    public init(from point: CGPoint, scroll: TileScroll) {
        pointer = point
        pressed = point
        start = CGPoint(x: point.x - scroll.origin.x, y: point.y - scroll.origin.y)
        seen = scroll.visible
    }

    private static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    private static func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// The box to draw, in the card.
    public func inCard(_ scroll: TileScroll) -> CGRect {
        Self.rect(CGPoint(x: start.x + scroll.origin.x, y: start.y + scroll.origin.y), pointer)
    }

    /// The box that selects, on the content: what it has passed over, never tiles that were not in view yet.
    public func onContent(_ scroll: TileScroll) -> CGRect {
        let end = CGPoint(x: pointer.x - scroll.origin.x, y: pointer.y - scroll.origin.y)
        guard Self.rect(start, end).intersects(scroll.visible) else { return .null }
        return Self.rect(Self.clamp(start, to: seen), Self.clamp(end, to: scroll.visible))
    }

    /// How far to scroll per frame: faster the further the pointer is dragged past the edge of what is in view.
    public func pull(_ scroll: TileScroll) -> CGVector {
        let view = scroll.visible.offsetBy(dx: scroll.origin.x, dy: scroll.origin.y)
        func step(_ p: CGFloat, _ from: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            if p > high, p > from { return min(2 + (p - high) * 0.25, 16) }
            if p < low, p < from { return -min(2 + (low - p) * 0.25, 16) }
            return 0
        }
        return CGVector(dx: step(pointer.x, pressed.x, view.minX, view.maxX), dy: step(pointer.y, pressed.y, view.minY, view.maxY))
    }
}
