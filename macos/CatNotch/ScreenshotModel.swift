import AppKit
import CoreServices
import Foundation
import Observation
import UniformTypeIdentifiers
import Vision
import CatNotchCore

/// Every screenshot and screen recording in the folder macOS saves them to, plus Clipboard captures, newest first.
/// The folder is watched with a file system event source (no polling), so a capture shows up as soon as macOS has saved it.
@MainActor @Observable
final class ScreenshotModel {
    private(set) var items: [URL] = []
    /// The folder macOS saves screenshots to (Screenshot app, Options, Save to).
    private(set) var folder: URL?
    /// macOS (or the folder's permissions) will not let us read `folder`; the card offers to open Settings.
    private(set) var blocked = false
    /// Shared Finder-style selection state for Screenshots.
    var selection = FileSelectionState<URL>()
    /// Brief feedback message (e.g. "Copied text").
    var statusMessage: String?

    private let store: CatNotchStore
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0
    private var enabled: Bool
    private var clipboardEnabled: Bool
    private var historyLimit: Int
    private(set) var pinnedPaths: Set<String>

    /// Screenshots removed from the card (the files stay). Paths only, so it is small enough to keep as is.
    private var hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenScreenshots") ?? []) {
        didSet { if hidden != oldValue { UserDefaults.standard.set(Array(hidden), forKey: "hiddenScreenshots") } }
    }

    /// Clipboard captures, written out here so they show (and drag out) like any other screenshot.
    private let clipFolder: URL
    /// Set only by tests, which must not read the user's screenshots.
    private let folderOverride: URL?
    /// What was on the clipboard at launch is not a new capture.
    private var clipboardChange = NSPasteboard.general.changeCount

    init(store: CatNotchStore, folder: URL? = nil, clipFolder: URL? = nil) {
        self.store = store
        folderOverride = folder
        self.clipFolder = clipFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatNotch/Clipboard Captures")
        enabled = store.data.showFiles
        clipboardEnabled = store.data.clipboardScreenshotsEnabled
        historyLimit = store.data.screenshotHistoryLimit
        pinnedPaths = Set(store.data.pinnedScreenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        // Lives as long as the app.
        _ = store.observe { [weak self] next in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.clipboardEnabled = next.clipboardScreenshotsEnabled
                let nextLimit = next.screenshotHistoryLimit
                let nextPinned = Set(next.pinnedScreenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
                let needsScan = self.historyLimit != nextLimit || self.pinnedPaths != nextPinned
                self.historyLimit = nextLimit
                self.pinnedPaths = nextPinned
                self.setEnabled(next.showFiles)
                if needsScan && self.enabled { self.scan() }
            }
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

    var selectedURLs: [URL] {
        items.filter { selection.selected.contains($0) }
    }

    func isPinned(_ url: URL) -> Bool {
        pinnedPaths.contains(url.standardizedFileURL.path)
    }

    func isClipboardCapture(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == clipFolder.standardizedFileURL.path
    }

    func setPinned(_ urls: [URL], pinned: Bool) {
        let targets = Set(urls.map { $0.standardizedFileURL.path })
        store.update { data in
            var current = Set(data.pinnedScreenshots.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
            if pinned {
                current.formUnion(targets)
            } else {
                current.subtract(targets)
            }
            data.pinnedScreenshots = Array(current).sorted()
        }
    }

    /// macOS sends no clipboard change event, so look when the Files view opens: a new bare image becomes a PNG.
    private func captureClipboard() {
        let board = NSPasteboard.general
        guard clipboardEnabled else {
            clipboardChange = board.changeCount
            return
        }
        guard board.changeCount != clipboardChange else { return }
        clipboardChange = board.changeCount
        guard Screenshots.isClipboardCapture(types: board.types?.map(\.rawValue) ?? []),
              let png = board.data(forType: .png)
                ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) })
        else { return }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        try? FileManager.default.createDirectory(at: clipFolder, withIntermediateDirectories: true)
        let target = clipFolder.appendingPathComponent("Clipboard \(stamp.string(from: Date())).png")
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        try? png.write(to: target)
    }

    /// Reads the save location again (it can change at any time) and, when it moved or the last try failed,
    /// opens and watches it again.
    func refresh() {
        let app = "com.apple.screencapture" as CFString
        CFPreferencesAppSynchronize(app)
        let location = CFPreferencesCopyAppValue("location" as CFString, app) as? String
        let next = folderOverride ?? Screenshots.folder(location: location, home: FileManager.default.homeDirectoryForCurrentUser)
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

    func askForAccess() {
        guard let folder, let id = Bundle.main.bundleIdentifier else { return }
        let services = Screenshots.privacyServices(for: folder, home: FileManager.default.homeDirectoryForCurrentUser)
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

    /// True when macOS marked the file as a screenshot or screen recording, in any system language.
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
        if !blocked {
            let here = [folder.standardizedFileURL.path, clipFolder.standardizedFileURL.path]
            hidden = hidden.filter { path in
                !here.contains(URL(fileURLWithPath: path).deletingLastPathComponent().standardizedFileURL.path)
                    || FileManager.default.fileExists(atPath: path)
            }
        }
        let hidden = hidden
        let saved = Screenshots.newest(in: folder) { !hidden.contains($0.path) && Self.isCapture($0) }
        let clips = Screenshots.keepNewest(in: clipFolder, count: 20, pinned: pinnedPaths).filter { !hidden.contains($0.path) }

        var seenPaths = Set<String>()
        let merged = (saved + clips).filter { seenPaths.insert($0.standardizedFileURL.path).inserted }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
            .map(\.0)

        let next = Screenshots.applyHistoryLimit(merged, limit: historyLimit, pinned: pinnedPaths)
        if next != items {
            items = next
            selection.prune(validIDs: Set(next))
        }
    }

    /// Takes screenshots off the card. User-owned files stay on disk; CatNotch's own Clipboard captures are deleted after a short grace period.
    func remove(_ urls: [URL]) {
        let unpinnedTargets = urls
        hidden.formUnion(unpinnedTargets.map(\.path))
        selection.selected.subtract(unpinnedTargets)
        for url in unpinnedTargets where isClipboardCapture(url) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { MainActor.assumeIsolated { [weak self] in
                try? FileManager.default.removeItem(at: url)
                self?.scan()
            } }
        }
        scan()
    }

    /// Clears all unpinned items from the screenshot history list without deleting original files.
    func clearUnpinnedHistory() {
        let toRemove = items.filter { !isPinned($0) }
        remove(toRemove)
    }

    func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard FileActions.confirmMoveToTrash(urls) else { return }
        let moved = FileActions.moveToTrash(urls)
        setPinned(Array(moved), pinned: false)
        selection.selected.subtract(moved)
        scan()
        FileActions.reportNotTrashed(urls.filter { !moved.contains($0) })
    }

    func copyAsImage(_ url: URL) {
        guard let image = NSImage(contentsOf: url), let tiff = image.tiffRepresentation else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            board.setData(png, forType: .png)
        }
        board.setData(tiff, forType: .tiff)
        showTransientStatus("Copied image")
    }

    func saveClipboardCapture(_ url: URL) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = url.lastPathComponent
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let dest = panel.url {
            try? FileManager.default.copyItem(at: url, to: dest)
            showTransientStatus("Saved file")
        }
    }

    func openInMarkup(_ url: URL) {
        if let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    func extractTextOCR(_ url: URL) {
        Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                await MainActor.run { [weak self] in self?.showTransientStatus("No text found") }
                return
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            let text = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            await MainActor.run { [weak self] in
                if text.isEmpty {
                    self?.showTransientStatus("No text found")
                } else {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(text, forType: .string)
                    self?.showTransientStatus("Copied text")
                }
            }
        }
    }

    private func showTransientStatus(_ message: String) {
        statusMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { MainActor.assumeIsolated { [weak self] in
            if self?.statusMessage == message { self?.statusMessage = nil }
        } }
    }

    private func watch(_ folder: URL) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
    }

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
