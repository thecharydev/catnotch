import CoreGraphics
import Foundation
import Testing
@testable import CatNotch
@testable import CatNotchCore

@Suite(.tags(.integration))
@MainActor
struct AppIntegrationTests {
    private func makeTempStore(configure: (inout StoreData) -> Void = { _ in }) throws -> (store: CatNotchStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatNotchAppIntegrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = CatNotchStore(
            directory: root.appendingPathComponent("store", isDirectory: true),
            legacyDirectory: root.appendingPathComponent("legacy", isDirectory: true)
        )
        store.update(configure)
        return (store, root)
    }

    // MARK: - ClaudeModel & ClaudeSessions

    @Test func claudeDraftPreservesStepPickedAndTypedState() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let claude = ClaudeModel(store: store)
        #expect(claude.draft(for: "req-1") == ClaudeDraft())

        claude.updateDraft(for: "req-1") { draft in
            draft.step = 2
            draft.picked["q1"] = ["Option A"]
            draft.typed["q2"] = "Custom response"
        }

        let updated = claude.draft(for: "req-1")
        #expect(updated.step == 2)
        #expect(updated.picked["q1"] == ["Option A"])
        #expect(updated.typed["q2"] == "Custom response")
        #expect(claude.draft(for: "req-other") == ClaudeDraft())
    }

    @Test func claudeHoldFinishedTracksPerDisplayHolds() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let claude = ClaudeModel(store: store)
        claude.holdFinished(true, displayID: 101)
        claude.holdFinished(true, displayID: 202)
        claude.holdFinished(false, displayID: 101)
        claude.clearHolds(displayID: 202)
        claude.dismissFinished()

        #expect(claude.finished == nil)
    }

    @Test func claudeSessionsWaitingAndWorkingOverridesAndArchive() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let configDir = root.appendingPathComponent("claude-config", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        var now = Date(timeIntervalSince1970: 1_700_000_000)
        let sessions = ClaudeSessions(configDir: configDir, now: { now }, alive: { _ in true })

        sessions.seen([
            "session_id": "s1",
            "hook_event_name": "PreToolUse",
            "tool_name": "Bash",
            "tool_input": ["command": "swift test"],
            "cwd": "/tmp/project-one"
        ])
        now = now.addingTimeInterval(5)
        sessions.seen([
            "session_id": "s2",
            "hook_event_name": "UserPromptSubmit",
            "cwd": "/tmp/project-two"
        ])

        sessions.waiting = ["s2"]
        let list = sessions.list
        let s1 = try #require(list.first { $0.id == "s1" })
        let s2 = try #require(list.first { $0.id == "s2" })
        #expect(s1.state == .working)
        #expect(s2.state == .waiting)

        let claude = ClaudeModel(store: store)
        claude.archive("s1")
        let visible = ClaudeArchive.visible(list, archived: store.data.claudeArchived)
        #expect(visible.contains(where: { $0.id == "s2" }))
        #expect(!visible.contains(where: { $0.id == "s1" }))
    }

    // MARK: - UpdateModel & UpdateCheckFailure

    @Test func updateModelStateFlagsAndWhatsNewToggle() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let update = UpdateModel(store: store)
        #expect(update.state == .idle)
        #expect(!update.busy)
        #expect(!update.isProgressVisible)
        #expect(!update.isInstalled)
        #expect(!update.hasUpdate)
        #expect(!update.canToggleWhatsNew)
        #expect(!update.showWhatsNewCard)
        #expect(!update.showNotchIndicator)

        update.toggleWhatsNew()
        #expect(update.isWhatsNewExpanded)
        #expect(!update.showWhatsNewCard)

        let page = WhatsNewPage(version: "2.0.0", titles: ["Multi-display Notch"], level: .bugFix, justUpdated: true)
        #expect(page.version == "2.0.0")
        #expect(page.titles == ["Multi-display Notch"])
        #expect(page.justUpdated)
    }

    @Test func updateCheckFailureClassifiesExpectedErrors() {
        let offline = UpdateCheckFailure.offline
        let rateLimited = UpdateCheckFailure.rateLimited(retryAfter: 60)
        let httpError = UpdateCheckFailure.httpError(statusCode: 503)
        let invalid = UpdateCheckFailure.invalidResponse
        let network = UpdateCheckFailure.network

        #expect(offline != network)
        #expect(rateLimited == .rateLimited(retryAfter: 60))
        #expect(httpError == .httpError(statusCode: 503))
        #expect(invalid == .invalidResponse)
    }

    // MARK: - UsageModel

    @Test func usageModelMergeUpdatesProviderWithoutDroppingOthers() throws {
        let (store, root) = try makeTempStore { data in
            data.setShowsUsage(.claude, true)
            data.setShowsUsage(.codex, true)
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let usage = UsageModel(store: store)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let claudeInitial = ProviderLimits(
            name: LimitsProvider.claude.name,
            reading: .limits([Limit(label: "SESSION", used: 20, resetsAt: now.addingTimeInterval(3600))]),
            at: now
        )
        let codexInitial = ProviderLimits(
            name: LimitsProvider.codex.name,
            reading: .limits([Limit(label: "SESSION", used: 45, resetsAt: now.addingTimeInterval(3600))]),
            at: now
        )
        usage.merge(claudeInitial)
        usage.merge(codexInitial)

        let claudeUpdated = ProviderLimits(
            name: LimitsProvider.claude.name,
            reading: .limits([Limit(label: "SESSION", used: 65, resetsAt: now.addingTimeInterval(1800))]),
            at: now.addingTimeInterval(60)
        )
        usage.merge(claudeUpdated)

        let providers = try #require(usage.providers)
        #expect(providers.count == 2)
        #expect(providers.first(where: { $0.name == LimitsProvider.claude.name })?.reading == claudeUpdated.reading)
        #expect(providers.first(where: { $0.name == LimitsProvider.codex.name })?.reading == codexInitial.reading)
    }

    // MARK: - ScreenshotModel & Screenshots

    @Test func screenshotClipboardCaptureClassificationAndIsolatedInit() throws {
        #expect(Screenshots.isClipboardCapture(types: ["public.png"]))
        #expect(Screenshots.isClipboardCapture(types: ["public.tiff"]))
        #expect(!Screenshots.isClipboardCapture(types: ["public.png", "public.file-url"]))
        #expect(!Screenshots.isClipboardCapture(types: ["public.png", "public.utf8-plain-text"]))
        #expect(!Screenshots.isClipboardCapture(types: []))

        let (store, root) = try makeTempStore { data in
            data.showFiles = false
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let screenshots = ScreenshotModel(store: store)
        #expect(screenshots.items.isEmpty)
        #expect(!screenshots.blocked)
    }

    @Test func showAllBelongsToOneDisplay() {
        let (one, two) = (NotchModel(open: CGSize(width: 320, height: 180)), NotchModel(open: CGSize(width: 320, height: 180)))
        one.shelfShowAll = true
        one.screenshotsShowAll = true
        #expect(!two.shelfShowAll)
        #expect(!two.screenshotsShowAll)
    }

    // MARK: - FocusModel, TaskModel, ShelfModel

    @Test func focusTaskAndShelfModelsUpdateStoreBackedState() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let focus = FocusModel(store: store)
        focus.setMinutes(25)
        #expect(focus.minutes == 25)
        focus.toggle()
        #expect(focus.phase == .running)
        focus.toggle()
        #expect(focus.phase == .paused)
        focus.reset()
        #expect(focus.phase == .idle)

        let tasks = TaskModel(store: store)
        tasks.add("Write integration tests")
        #expect(tasks.open.count == 1)
        let added = try #require(tasks.open.first)
        tasks.toggle(added.id)
        #expect(tasks.open.isEmpty)
        #expect(tasks.done.count == 1)
        tasks.clearDone()
        #expect(tasks.done.isEmpty)

        let fileA = root.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: fileA)

        let shelf = ShelfModel(store: store)
        shelf.add([fileA])
        #expect(shelf.entries.count == 1)
        let entry = try #require(shelf.entries.first)
        shelf.remove(entry)
        #expect(shelf.entries.isEmpty)
    }

    // MARK: - SettingsWindow

    @Test func settingsWindowInstallsMainMenuAndStoresNotchBottomCallback() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let window = SettingsWindow(
            store: store,
            focus: FocusModel(store: store),
            agenda: AgendaModel(store: store),
            usage: UsageModel(store: store),
            claude: ClaudeModel(store: store),
            update: UpdateModel(store: store)
        )
        window.notchBottom = { 800 }
        #expect(window.notchBottom() == 800)
        SettingsWindow.installMainMenu()
    }
}
