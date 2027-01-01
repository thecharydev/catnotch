import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers
import CatNotchCore

/// One shelf file with where it is now (nil when it is gone).
struct ShelfEntry: Identifiable, Equatable {
    let ref: FileRef
    let url: URL?
    var id: String { ref.path }
    var name: String { (ref.path as NSString).lastPathComponent }
    var pinned: Bool { ref.pinned }
}

/// The shelf for every display's Notch. It mirrors the store, so a file dropped on one display shows on all.
@MainActor @Observable
final class ShelfModel {
    private(set) var entries: [ShelfEntry] = []
    /// Shared Finder-style selection state for the shelf.
    var selection = FileSelectionState<String>()
    private let store: CatNotchStore

    private let pastedFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("CatNotch/Pasted Images")

    init(store: CatNotchStore) {
        self.store = store
        entries = Self.entries(store.data)
        // Lives as long as the app.
        _ = store.observe { [weak self] next in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.entries = Self.entries(next)
                self.selection.prune(validIDs: Set(self.entries.map(\.id)))
            }
        }
        refresh()
    }

    private static func entries(_ data: StoreData) -> [ShelfEntry] {
        data.shelf.map { ShelfEntry(ref: $0, url: $0.url) }
    }

    var selectedEntries: [ShelfEntry] {
        entries.filter { selection.selected.contains($0.id) }
    }

    var selectedURLs: [URL] {
        selectedEntries.compactMap(\.url)
    }

    func add(_ urls: [URL]) {
        store.addToShelf(urls)
    }

    func remove(_ entry: ShelfEntry) {
        store.removeFromShelf(path: entry.ref.path)
        selection.selected.remove(entry.id)
    }

    func remove(_ entries: [ShelfEntry]) {
        let ids = entries.map(\.id)
        store.removeFromShelf(paths: ids)
        selection.selected.subtract(ids)
    }

    func removeUnpinned() {
        store.removeUnpinnedFromShelf()
        selection.prune(validIDs: Set(entries.map(\.id)))
    }

    func setPinned(_ entries: [ShelfEntry], pinned: Bool) {
        store.setPinnedShelf(paths: entries.map(\.id), pinned: pinned)
    }

    func move(from sourceId: String, to targetId: String) {
        store.moveShelfItem(from: sourceId, to: targetId)
    }

    func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Shelf"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            add(panel.urls)
        }
    }

    func locateMissing(_ entry: ShelfEntry) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Locate “\(entry.name)”"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            let wasPinned = entry.pinned
            store.removeFromShelf(path: entry.ref.path)
            store.addToShelf([url])
            if wasPinned {
                store.setPinnedShelf(paths: [url.standardizedFileURL.path], pinned: true)
            }
        }
    }

    @discardableResult
    func pasteFromClipboard() -> Bool {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            add(urls)
            return true
        }
        if let png = board.data(forType: .png)
            ?? board.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            let stamp = DateFormatter()
            stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            try? FileManager.default.createDirectory(at: pastedFolder, withIntermediateDirectories: true)
            let dest = pastedFolder.appendingPathComponent("Pasted \(stamp.string(from: Date())).png")
            if (try? png.write(to: dest)) != nil {
                add([dest])
                return true
            }
        }
        return false
    }

    func trash(_ entries: [ShelfEntry]) {
        let urls = entries.compactMap(\.url)
        guard !urls.isEmpty else { return }
        guard FileActions.confirmMoveToTrash(urls) else { return }
        let moved = FileActions.moveToTrash(urls)
        remove(entries.filter { $0.url.map(moved.contains) ?? true }) // one that could not be moved stays on the shelf
        FileActions.reportNotTrashed(urls.filter { !moved.contains($0) })
    }

    /// Follows files that moved since the shelf was last looked at and runs optional auto-cleanup (disabled by default).
    func refresh() {
        store.cleanupShelfIfNeeded()
        store.refreshShelf()
        entries = Self.entries(store.data)
        selection.prune(validIDs: Set(entries.map(\.id)))
    }
}
