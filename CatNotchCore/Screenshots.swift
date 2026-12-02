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

    /// The `limit` newest PNG and JPEG files in `folder` that `isCapture` accepts, newest first.
    /// `isCapture` is asked newest first, for at most the 40 newest images (a Desktop can hold hundreds).
    public static func newest(in folder: URL, limit: Int, isCapture: (URL) -> Bool) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        let images = files.filter { ["png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
            .map { ($0, (try? $0.resourceValues(forKeys: Set(keys)).creationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        var found: [URL] = []
        for (url, _) in images.prefix(40) where found.count < limit && isCapture(url) { found.append(url) }
        return found
    }
}
