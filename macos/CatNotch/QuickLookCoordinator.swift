import AppKit
import Quartz

/// Coordinates native macOS `QLPreviewPanel` for Files and Screenshots,
/// keeping the Notch open while previewing and restoring keyboard focus on dismissal.
@MainActor
final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()

    private(set) var urls: [URL] = [] {
        didSet { previewItems = urls.map { $0 as NSURL } }
    }
    private nonisolated(unsafe) var previewItems: [NSURL] = []
    private(set) var isOpen = false
    private weak var hostWindow: NSWindow?
    private var onDismiss: (() -> Void)?

    private override init() {
        super.init()
    }

    func toggle(urls: [URL], initialIndex: Int = 0, from window: NSWindow?, onDismiss: @escaping () -> Void) {
        guard !urls.isEmpty else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            close()
            return
        }
        open(urls: urls, initialIndex: initialIndex, from: window, onDismiss: onDismiss)
    }

    func open(urls: [URL], initialIndex: Int = 0, from window: NSWindow?, onDismiss: @escaping () -> Void) {
        guard !urls.isEmpty else { return }
        self.urls = urls
        self.hostWindow = window
        self.onDismiss = onDismiss
        self.isOpen = true

        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = min(max(0, initialIndex), urls.count - 1)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
        }
        finishDismiss()
    }

    func beginControl(for panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }

    func endControl(for panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
        finishDismiss()
    }

    private func finishDismiss() {
        guard isOpen else { return }
        isOpen = false
        let dismiss = onDismiss
        onDismiss = nil
        hostWindow?.makeKey()
        dismiss?()
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItems.count
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        guard index >= 0, index < previewItems.count else { return nil }
        return previewItems[index]
    }

    // MARK: - QLPreviewPanelDelegate

    private enum KeyCode {
        static let space = 49
        static let escape = 53
        static let left = 123
        static let right = 124
        static let down = 125
        static let up = 126
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        let keyCode = Int(event.keyCode)
        return MainActor.assumeIsolated {
            switch keyCode {
            case KeyCode.space, KeyCode.escape:
                close()
                return true
            case KeyCode.left, KeyCode.up:
                if !urls.isEmpty {
                    let prev = (panel.currentPreviewItemIndex - 1 + urls.count) % urls.count
                    panel.currentPreviewItemIndex = prev
                }
                return true
            case KeyCode.right, KeyCode.down:
                if !urls.isEmpty {
                    let next = (panel.currentPreviewItemIndex + 1) % urls.count
                    panel.currentPreviewItemIndex = next
                }
                return true
            default:
                return false
            }
        }
    }
}
