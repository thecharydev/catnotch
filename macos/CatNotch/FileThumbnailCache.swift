import AppKit
import QuickLookThumbnailing

/// Asynchronous, memory-bounded thumbnail cache with modification-date invalidation,
/// request cancellation, and crisp Retina drag-preview rendering.
@MainActor
final class FileThumbnailCache {
    static let shared = FileThumbnailCache()

    private final class CacheEntry: NSObject {
        let image: NSImage
        let modifiedAt: Date?
        init(image: NSImage, modifiedAt: Date?) {
            self.image = image
            self.modifiedAt = modifiedAt
        }
    }

    private let cache: NSCache<NSString, CacheEntry> = {
        let c = NSCache<NSString, CacheEntry>()
        c.countLimit = 250
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    private var inFlight: [String: QLThumbnailGenerator.Request] = [:]

    private init() {}

    private func cacheKey(for url: URL, side: CGFloat) -> String {
        "\(url.standardizedFileURL.path)#\(Int(side.rounded()))"
    }

    private func modificationDate(for url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Returns a cached thumbnail immediately if valid (not stale), or nil.
    func cachedThumbnail(for url: URL, side: CGFloat) -> NSImage? {
        let key = cacheKey(for: url, side: side) as NSString
        guard let entry = cache.object(forKey: key) else { return nil }
        let currentMtime = modificationDate(for: url)
        if entry.modifiedAt != currentMtime {
            cache.removeObject(forKey: key)
            return nil
        }
        return entry.image
    }

    /// Generates and caches a thumbnail asynchronously, cancelling any superseded request for the same key.
    func thumbnail(for url: URL, side: CGFloat) async -> NSImage? {
        if let hit = cachedThumbnail(for: url, side: side) {
            return hit
        }

        let key = cacheKey(for: url, side: side)
        if let previous = inFlight[key] {
            QLThumbnailGenerator.shared.cancel(previous)
            inFlight[key] = nil
        }

        let mtime = modificationDate(for: url)
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: side, height: side),
            scale: 2,
            representationTypes: .thumbnail
        )
        inFlight[key] = request

        let image: NSImage? = await withCheckedContinuation { (done: CheckedContinuation<NSImage?, Never>) in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                done.resume(returning: rep?.nsImage)
            }
        }

        if inFlight[key] === request {
            inFlight[key] = nil
        }

        guard !Task.isCancelled, let image else { return nil }
        let cost = Int(image.size.width * image.size.height * 16)
        cache.setObject(CacheEntry(image: image, modifiedAt: mtime), forKey: key as NSString, cost: max(1, cost))
        return image
    }

    func cancel(for url: URL, side: CGFloat) {
        let key = cacheKey(for: url, side: side)
        if let request = inFlight.removeValue(forKey: key) {
            QLThumbnailGenerator.shared.cancel(request)
        }
    }

    func invalidate(url: URL) {
        // Remove common sizes used in tiles and drag previews.
        for side in [52, 64, 72] as [CGFloat] {
            cache.removeObject(forKey: cacheKey(for: url, side: side) as NSString)
        }
    }

    /// Returns a crisp Retina `NSImage` for drag previews without blocking the main thread:
    /// uses cached thumbnail if available, otherwise falls back to the native file/folder icon.
    func immediateDragPreview(for url: URL, maxSide: CGFloat = 58, badgeCount: Int? = nil) -> (image: NSImage, size: NSSize) {
        let cached = cachedThumbnail(for: url, side: 52) ?? cachedThumbnail(for: url, side: maxSide)
        let isThumbnail = cached != nil
        let raw = cached ?? NSWorkspace.shared.icon(forFile: url.path)

        let sourceSize = raw.size.width > 0 && raw.size.height > 0 ? raw.size : NSSize(width: maxSide, height: maxSide)
        let aspect = sourceSize.width / sourceSize.height
        let fitted: NSSize
        if aspect >= 1 {
            fitted = NSSize(width: maxSide, height: max(20, (maxSide / aspect).rounded()))
        } else {
            fitted = NSSize(width: max(20, (maxSide * aspect).rounded()), height: maxSide)
        }

        let badgePad: CGFloat = badgeCount != nil ? 10 : 0
        let canvasSize = NSSize(width: fitted.width + badgePad, height: fitted.height + badgePad)

        let rendered = NSImage(size: canvasSize, flipped: false) { _ in
            let imageRect = NSRect(x: 0, y: 0, width: fitted.width, height: fitted.height)

            if isThumbnail {
                NSGraphicsContext.saveGraphicsState()
                let path = NSBezierPath(roundedRect: imageRect, xRadius: 8, yRadius: 8)
                path.addClip()
                raw.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                NSColor.white.withAlphaComponent(0.22).setStroke()
                path.lineWidth = 1.5
                path.stroke()
                NSGraphicsContext.restoreGraphicsState()
            } else {
                raw.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            if let count = badgeCount, count > 1 {
                let text = "\(count)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: NSColor.white
                ]
                let textSize = text.size(withAttributes: attrs)
                let pillWidth = max(20, textSize.width + 10)
                let pillHeight: CGFloat = 18
                let pillRect = NSRect(
                    x: canvasSize.width - pillWidth,
                    y: canvasSize.height - pillHeight,
                    width: pillWidth,
                    height: pillHeight
                )
                let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillHeight / 2, yRadius: pillHeight / 2)
                NSColor.systemRed.setFill()
                pill.fill()
                NSColor.white.withAlphaComponent(0.85).setStroke()
                pill.lineWidth = 1
                pill.stroke()

                let textOrigin = NSPoint(
                    x: pillRect.midX - textSize.width / 2,
                    y: pillRect.midY - textSize.height / 2
                )
                text.draw(at: textOrigin, withAttributes: attrs)
            }
            return true
        }
        return (rendered, canvasSize)
    }
}
