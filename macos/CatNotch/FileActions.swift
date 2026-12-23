import AppKit
import Foundation

/// Shared native macOS Finder & file actions used across Files and Screenshots.
@MainActor
enum FileActions {
    static func open(_ urls: [URL]) {
        for url in urls {
            NSWorkspace.shared.open(url)
        }
    }

    static func openWithApps(for urls: [URL]) -> [URL] {
        guard let first = urls.first else { return [] }
        var common = NSWorkspace.shared.urlsForApplications(toOpen: first)
        for url in urls.dropFirst() {
            let set = Set(NSWorkspace.shared.urlsForApplications(toOpen: url))
            common = common.filter { set.contains($0) }
        }
        return common
    }

    static func open(_ urls: [URL], withApp appURL: URL) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }

    static func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func copyFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls as [NSURL])
    }

    static func copyFilePaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    static func canAirDrop(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        return NSSharingService(named: .sendViaAirDrop)?.canPerform(withItems: urls) == true
    }

    static func airDrop(_ urls: [URL]) {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return }
        service.perform(withItems: urls)
    }

    static func share(_ urls: [URL], from view: NSView? = nil) {
        guard !urls.isEmpty else { return }
        let anchorView = view ?? NSApp.keyWindow?.contentView
        guard let anchorView else { return }
        let picker = NSSharingServicePicker(items: urls)
        let rect = NSRect(x: anchorView.bounds.midX, y: anchorView.bounds.midY, width: 1, height: 1)
        picker.show(relativeTo: rect, of: anchorView, preferredEdge: .minY)
    }

    /// Confirms before moving original user files to the Trash.
    static func confirmMoveToTrash(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if urls.count == 1, let first = urls.first {
            alert.messageText = "Move “\(first.lastPathComponent)” to Trash?"
        } else {
            alert.messageText = "Move \(urls.count) items to Trash?"
        }
        alert.informativeText = "The original files will be moved to the Trash."
        let trashButton = alert.addButton(withTitle: "Move to Trash")
        trashButton.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
