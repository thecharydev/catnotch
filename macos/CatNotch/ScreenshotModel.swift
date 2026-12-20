import AppKit
import CoreServices
import Foundation
import Observation
import CatNotchCore

/// Every screenshot in the folder macOS saves them to, plus Clipboard captures, newest first. The folder is
/// watched with a file system event source (no polling), so a capture shows up as soon as macOS has saved it.
@MainActor @Observable
final class ScreenshotModel {
    private(set) var items: [URL] = []
    /// The folder macOS saves screenshots to (Screenshot app, Options, Save to).
    private(set) var folder: URL?
    /// macOS (or the folder's permissions) will not let us read `folder`; the card offers to open Settings.
    private(set) var blocked = false
    /// Show All: the Files page gives the whole Notch to the screenshots, as a grid.
    var showAll = false
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0
    private var enabled: Bool
    /// Screenshots removed from the card (the files stay). Paths only, so it is small enough to keep as is.
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenScreenshots") ?? []) {
        didSet { if hidden != oldValue { UserDefaults.standard.set(Array(hidden), forKey: "hiddenScreenshots") } }
    }

    /// Clipboard captures, written out here so they show (and drag out) like any other screenshot.
    private let clipFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CatNotch/Clipboard Captures")
    /// What was on the clipboard at launch is not a new capture.
    private var clipboardChange = NSPasteboard.general.changeCount

    init(store: CatNotchStore) {
        enabled = store.data.showFiles
        // Lives as long as the app.
        _ = store.observe { [weak self] next in
            MainActor.assumeIsolated { self?.setEnabled(next.showFiles) }
        }
        if enabled { refresh() }
    }

    private func setEnabled(_ on: Bool) {
        guard enabled != on else { return }
        enabled = on
        if on {
            refresh()
        } else {
            source?.cancel()
            source = nil
            generation += 1
        }
    }

    /// macOS sends no clipboard change event, so look when the Files view opens: a new bare image becomes a PNG.
    private func captureClipboard() {
        let board = NSPasteboard.general
        guard board.changeCount != clipboardChange else { return }
        clipboardChange = board.changeCount
        guard Screenshots.isClipboardCapture(types: board.types?.map(\.rawValue) ?? []),
              let png = board.data(forType: .png)
                ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
        else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        try? FileManager.default.createDirectory(at: clipFolder, withIntermediateDirectories: true)
        try? png.write(to: clipFolder.appendingPathComponent("Clipboard \(stamp.string(from: Date())).png"))
    }

    /// Reads the save location again (it can change at any time) and, when it moved or the last try failed,
    /// opens and watches it again. The first read of a protected folder (Desktop, Documents, Downloads, a volume)
    /// is what makes macOS ask for access; after a "Don't Allow" it never asks again, so `blocked` says so.
    func refresh() {
        let app = "com.apple.screencapture" as CFString
        CFPreferencesAppSynchronize(app) // the location is another app's setting: drop our cached copy
        let location = CFPreferencesCopyAppValue("location" as CFString, app) as? String
        let next = Screenshots.folder(location: location, home: FileManager.default.homeDirectoryForCurrentUser)
        if next != folder || (enabled && source == nil) {
            source?.cancel()
            source = nil
            folder = next
            blocked = Screenshots.isBlocked(next)
            if enabled && !blocked { watch(next) }
        }
        captureClipboard()
        scan()
    }

    /// Allow Access: macOS has no "ask again" call, and stays silent after a "Don't Allow". So clear CatNotch's own
    /// answer for the folder's privacy service, and read the folder, which brings up the system prompt.
    /// When there is still no access (no prompt came, or the answer was no), open Files & Folders instead.
    func askForAccess() {
        guard let folder, let id = Bundle.main.bundleIdentifier else { return }
        let services = Screenshots.privacyServices(for: folder, home: FileManager.default.homeDirectoryForCurrentUser)
        // Off the main thread: the read waits while the prompt is up.
        Task.detached {
            for service in services {
                let reset = Process()
                reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                reset.arguments = ["reset", service, id]
                reset.standardOutput = FileHandle.nullDevice
                reset.standardError = FileHandle.nullDevice
                try? reset.run()
                reset.waitUntilExit()
            }
            let stillBlocked = Screenshots.isBlocked(folder)
            await MainActor.run { [weak self] in
                if stillBlocked {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
                self?.refresh()
            }
        }
    }

    /// True when macOS marked the file as a screenshot, in any system language. Reads the extended attribute
    /// macOS writes itself (what Spotlight later indexes), so it works before, or without, Spotlight indexing.
    private static func isCapture(_ url: URL) -> Bool {
        let name = "com.apple.metadata:kMDItemIsScreenCapture"
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return false }
        var data = Data(count: size)
        guard data.withUnsafeMutableBytes({ getxattr(url.path, name, $0.baseAddress, size, 0, 0) }) == size else { return false }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? Bool == true
    }

    private func scan() {
        guard let folder else { return }
        // A removed screenshot whose file is gone will not come back: forget it, so the list does not grow forever.
        // Only for the folders we can read now: an unreadable or unmounted one would look empty and forget them all.
        if !blocked {
            let here = [folder.standardizedFileURL.path, clipFolder.standardizedFileURL.path]
            hidden = hidden.filter { path in
                !here.contains(URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path)
                    || FileManager.default.fileExists(atPath: path)
            }
        }
        let hidden = hidden
        let saved = Screenshots.newest(in: folder) { !hidden.contains($0.path) && Self.isCapture($0) }
        let clips = Screenshots.keepNewest(in: clipFolder, count: 20).filter { !hidden.contains($0.path) }
        // Each date read once: a full Desktop is hundreds of files.
        let next = (saved + clips).map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }.map(\.0)
        if next != items { items = next }
    }

    /// Takes screenshots off the card. The user's files stay; a Clipboard capture is CatNotch's own copy and
    /// nothing could show it again, so it is deleted, a little later, as an app it was just dropped on may still be reading it.
    /// ponytail: a fixed delay; quit before it and the copy stays (hidden) until the 20 copy cap takes it.
    func remove(_ urls: [URL]) {
        hidden.formUnion(urls.map(\.path))
        for url in urls where url.deletingLastPathComponent().standardizedFileURL.path == clipFolder.standardizedFileURL.path {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { [weak self] in
                try? FileManager.default.removeItem(at: url)
                self?.scan()
            } }
        }
        scan()
    }

    func trash(_ url: URL) {
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        scan()
    }

    private func watch(_ folder: URL) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return } // no such folder, or no permission yet: nothing to show
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

    /// The folder changed. The file can land in more than one go and Spotlight flags it a moment later, so look
    /// again a few times (one shots, and only the latest change's).
    private func changed() {
        generation += 1
        let mine = generation
        for delay in [0.3, 0.8, 1.6, 3.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { [weak self] in
                if let self, self.generation == mine { self.scan() }
            } }
        }
    }
}
