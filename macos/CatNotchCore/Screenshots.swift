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

    /// The `limit` newest PNG and JPEG files in `folder` that `isCapture` accepts, newest first (every one by default).
    public static func newest(in folder: URL, limit: Int = .max, isCapture: (URL) -> Bool) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        let images = files.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var found: [URL] = []
        for (url, _) in images where found.count < limit && isCapture(url) { found.append(url) }
        return found
    }

    /// The `count` newest images in `folder`, newest first. The older ones are deleted: Clipboard captures are
    /// CatNotch's own copies, and with every screenshot on the card none would ever fall off by itself.
    public static func keepNewest(in folder: URL, count: Int) -> [URL] {
        let all = newest(in: folder) { _ in true }
        for old in all.dropFirst(count) { try? FileManager.default.removeItem(at: old) }
        return Array(all.prefix(count))
    }

    /// The tiles a selection box touches, from each tile's frame in the box's coordinates.
    public static func touched<ID: Hashable>(by box: CGRect, frames: [ID: CGRect]) -> Set<ID> {
        Set(frames.filter { $0.value.intersects(box) }.keys)
    }
}
