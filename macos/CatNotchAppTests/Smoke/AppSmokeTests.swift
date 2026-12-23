import CoreGraphics
import Foundation
import Testing
@testable import CatNotch
@testable import CatNotchCore

@Suite(.tags(.smoke))
@MainActor
struct AppSmokeTests {
    private func makeTempStore(configure: (inout StoreData) -> Void = { _ in }) throws -> (store: CatNotchStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatNotchAppSmokeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = CatNotchStore(
            directory: root.appendingPathComponent("store", isDirectory: true),
            legacyDirectory: root.appendingPathComponent("legacy", isDirectory: true)
        )
        store.update(configure)
        return (store, root)
    }

    @Test func notchModelInitializesWithExpectedDefaults() {
        let model = NotchModel(open: CGSize(width: 320, height: 180))
        #expect(!model.isOpen)
        #expect(!model.locked)
        #expect(!model.peek)
        #expect(model.page == .home)
        #expect(model.launchMode == .idle)
    }

    @Test func appModelsInitializeWithIsolatedStore() throws {
        let (store, root) = try makeTempStore { data in
            data.showFiles = false
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let focus = FocusModel(store: store)
        let tasks = TaskModel(store: store)
        let usage = UsageModel(store: store)
        let claude = ClaudeModel(store: store)
        let update = UpdateModel(store: store)
        let shelf = ShelfModel(store: store)
        let screenshots = ScreenshotModel(store: store)

        #expect(focus.phase == .idle)
        #expect(tasks.open.isEmpty)
        #expect(usage.providers == nil)
        #expect(claude.requests.isEmpty)
        #expect(update.state == .idle)
        #expect(shelf.entries.isEmpty)
        #expect(screenshots.items.isEmpty)
    }

    @Test func settingsWindowInitializesWithIsolatedModels() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let focus = FocusModel(store: store)
        let agenda = AgendaModel(store: store)
        let usage = UsageModel(store: store)
        let claude = ClaudeModel(store: store)
        let update = UpdateModel(store: store)

        let window = SettingsWindow(
            store: store,
            focus: focus,
            agenda: agenda,
            usage: usage,
            claude: claude,
            update: update
        )
        window.notchBottom = { 720 }
        #expect(window.notchBottom() == 720)
    }
}
