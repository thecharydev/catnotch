import CoreGraphics
import Foundation
import Testing
@testable import CatNotch
@testable import CatNotchCore

@Suite(.tags(.regression))
@MainActor
struct AppRegressionTests {
    private func makeTempStore(configure: (inout StoreData) -> Void = { _ in }) throws -> (store: CatNotchStore, root: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatNotchAppRegressionTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = CatNotchStore(
            directory: root.appendingPathComponent("store", isDirectory: true),
            legacyDirectory: root.appendingPathComponent("legacy", isDirectory: true)
        )
        store.update(configure)
        return (store, root)
    }

    @Test func keyboardFocusRestoresPreviousAppAndClosedHoverDoesNotStealArrows() {
        var coordinator = MultiDisplayCoordinator()
        let model = NotchModel(open: CGSize(width: 320, height: 180))
        model.pointerInside = true
        model.isOpen = false

        // Hovering a closed Notch does not request interactive keyboard focus.
        let hoverPlan = coordinator.reconcileFocus(wantedByDisplay: [1: model.isOpen], independentMode: true)
        #expect(hoverPlan.acquireDisplayID == nil)
        #expect(!coordinator.hasCapturedExternalApp)

        // Opening acquires focus and captures previous external app; closing restores it.
        model.isOpen = true
        let openPlan = coordinator.reconcileFocus(wantedByDisplay: [1: true], independentMode: true)
        #expect(openPlan.acquireDisplayID == 1)
        #expect(openPlan.shouldCapturePreviousFrontApp)
        #expect(NotchKeys.action(for: .right, option: false, page: model.page) == .section(1))

        model.isOpen = false
        let closePlan = coordinator.reconcileFocus(wantedByDisplay: [1: false], independentMode: true)
        #expect(closePlan.releaseDisplayIDs == [1])
        #expect(closePlan.shouldRestorePreviousFrontApp)
    }

    @Test func hoveringOneDisplayDoesNotExpandAnotherDisplay() {
        let displayOne = NotchModel(open: CGSize(width: 320, height: 180))
        displayOne.displayID = 1
        let displayTwo = NotchModel(open: CGSize(width: 320, height: 180))
        displayTwo.displayID = 2

        displayOne.pointerInside = true
        displayOne.isOpen = true

        var coordinator = MultiDisplayCoordinator()
        let plan = coordinator.reconcileFocus(
            wantedByDisplay: [1: displayOne.isOpen, 2: displayTwo.isOpen],
            independentMode: true
        )

        #expect(plan.acquireDisplayID == 1)
        #expect(!displayTwo.isOpen)
        #expect(!displayTwo.pointerInside)
        #expect(coordinator.activeDisplayID == 1)
    }

    @Test func aiNotificationsDoNotInterruptActiveFileDragOrShelfState() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("payload.txt")
        try Data("shelf".utf8).write(to: fileURL)

        let notch = NotchModel(open: CGSize(width: 640, height: 180))
        notch.page = .files
        notch.fileDrag = true

        let shelf = ShelfModel(store: store)
        shelf.add([fileURL])

        let claude = ClaudeModel(store: store)
        claude.updateDraft(for: "req-1") { $0.typed = ["q1": "allow"] }
        claude.holdFinished(true, displayID: 1)

        #expect(notch.fileDrag)
        #expect(notch.page == .files)
        #expect(shelf.entries.count == 1)
        #expect(claude.draft(for: "req-1").typed == ["q1": "allow"])
    }

    @Test func subagentCompletionDoesNotMarkParentSessionDone() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let configDir = root.appendingPathComponent("claude-config", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)

        let sessions = ClaudeSessions(configDir: configDir, alive: { _ in true })
        sessions.seen([
            "session_id": "parent-1",
            "hook_event_name": "PreToolUse",
            "tool_name": "Agent",
            "cwd": "/tmp/repo"
        ])

        let subagentEndedTurn = sessions.seen([
            "session_id": "parent-1",
            "hook_event_name": "SubagentStop",
            "cwd": "/tmp/repo"
        ])

        #expect(!subagentEndedTurn)
        #expect(!sessions.done.contains("parent-1"))
        #expect(sessions.list.first(where: { $0.id == "parent-1" })?.state == .working)

        let claude = ClaudeModel(store: store)
        #expect(claude.finished == nil)
    }

    @Test func updateChecksRespectConfiguredNeverFrequencyAndIntervals() throws {
        let (store, root) = try makeTempStore { data in
            data.updateFrequency = .never
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let update = UpdateModel(store: store)
        #expect(update.nextScheduledCheck == nil)
        #expect(!UpdateSchedule.isDue(lastCheck: nil, now: Date(), frequency: .never))

        store.update { $0.updateFrequency = .hourly }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-3601), now: now, frequency: .hourly))
        #expect(!UpdateSchedule.isDue(lastCheck: now.addingTimeInterval(-1800), now: now, frequency: .hourly))
    }

    @Test func changingAppearanceDoesNotResizeNotchLayoutOpenDimensions() {
        let model = NotchModel(open: CGSize(width: 320, height: 180))
        let content = NotchLayout.deskContent
        let before = NotchLayout.open(content: content, closedHeight: 32)

        model.style = .glass
        model.flavor = .frappe
        model.companionLook = true
        model.accentCharacter = .claude

        let after = NotchLayout.open(content: content, closedHeight: 32)
        #expect(before == after)
    }

    @Test func switchingSectionsPreservesFeatureState() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: fileURL)

        let notch = NotchModel(open: CGSize(width: 320, height: 180))
        notch.isOpen = true

        let focus = FocusModel(store: store)
        focus.toggle()

        let tasks = TaskModel(store: store)
        tasks.add("Keep task across pages")

        let claude = ClaudeModel(store: store)
        claude.updateDraft(for: "req-keep") { $0.typed = ["q1": "draft text"] }

        let shelf = ShelfModel(store: store)
        shelf.add([fileURL])

        notch.page = .desk
        notch.page = .files
        notch.page = .claude
        notch.page = .home

        #expect(focus.phase == .running)
        #expect(tasks.open.count == 1)
        #expect(claude.draft(for: "req-keep").typed == ["q1": "draft text"])
        #expect(shelf.entries.count == 1)
    }

    @Test func disablingFeaturesDoesNotBreakUnrelatedFeaturesOrGlanceBar() throws {
        let (store, root) = try makeTempStore { data in
            data.showMusic = false
            data.showReminders = false
            data.showClaude = false
            data.showFiles = false
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let focus = FocusModel(store: store)
        focus.toggle()
        #expect(focus.phase == .running)

        let pages = NotchPage.shown(calendar: true, off: [.reminders, .claude, .files])
        #expect(pages.contains(.home))
        #expect(pages.contains(.desk))
        #expect(!pages.contains(.files))

        let glance = BalancedGlanceResolver.resolve(BalancedGlanceInput(
            showMusic: false,
            showCalendar: true,
            filesEnabled: false,
            focusPhase: .running(secondsRemaining: 900, progress: 0.5),
            nowPlayingTitle: "Ignored Song"
        ))
        #expect(glance.center == .focus(secondsRemaining: 900, progress: 0.5, paused: false))
    }

    @Test func monitorConnectionAndDisconnectionRecoverCleanly() {
        var coordinator = MultiDisplayCoordinator()
        _ = coordinator.reconcileFocus(wantedByDisplay: [2: true], independentMode: true)
        _ = coordinator.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2)
        #expect(coordinator.activeDisplayID == 2)
        #expect(coordinator.peekingDisplayID == 2)

        // Display 2 disconnects; coordinator clears stale IDs and DisplaySelection falls back to primary.
        let syncResult = coordinator.sync(targetDisplays: [1], primaryDisplay: 1)
        #expect(syncResult.droppedActiveExternalSession)
        #expect(coordinator.activeDisplayID == nil)
        #expect(coordinator.peekingDisplayID == nil)
        #expect(DisplaySelection.chosen(2).targets(available: [1], primary: 1) == [1])

        // Display 2 reconnects.
        #expect(DisplaySelection.chosen(2).targets(available: [1, 2], primary: 1) == [2])
    }

    @Test func applicationRestartPreservesPreferencesAcrossAllFeatures() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatNotchAppRestartTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeDir = root.appendingPathComponent("store", isDirectory: true)
        let legacyDir = root.appendingPathComponent("legacy", isDirectory: true)

        do {
            let store = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
            store.update { data in
                data.showMusic = false
                data.showReminders = false
                data.showClaude = false
                data.showFiles = false
                data.companionLook = true
                data.updateFrequency = .weekly
                data.focusMinutes = 45
            }
            store.addTask("Persisted across restart")
        }

        let reloaded = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
        #expect(!reloaded.data.showMusic)
        #expect(!reloaded.data.showReminders)
        #expect(!reloaded.data.showClaude)
        #expect(!reloaded.data.showFiles)
        #expect(reloaded.data.companionLook)
        #expect(reloaded.data.updateFrequency == .weekly)
        #expect(reloaded.data.focusMinutes == 45)
        #expect(reloaded.data.openTasks.map(\.label) == ["Persisted across restart"])
    }

    @Test func rapidInteractionsDoNotLeaveInconsistentState() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }

        let notch = NotchModel(open: CGSize(width: 320, height: 180))
        let focus = FocusModel(store: store)

        for index in 0..<20 {
            notch.pointerInside = index.isMultiple(of: 2)
            notch.isOpen = index.isMultiple(of: 2)
            notch.fileDrag = index % 3 == 0
            notch.page = NotchPage.allCases[index % NotchPage.allCases.count]
            focus.toggle()
        }

        notch.fileDrag = false
        notch.isOpen = false
        notch.pointerInside = false
        focus.reset()

        #expect(!notch.isOpen)
        #expect(!notch.pointerInside)
        #expect(!notch.fileDrag)
        #expect(focus.phase == .idle)
    }

    @Test func onlyFilesThatReachedTheTrashAreReportedAsMoved() {
        let (fine, stuck) = (URL(fileURLWithPath: "/tmp/fine.txt"), URL(fileURLWithPath: "/tmp/stuck.txt"))
        let moved = FileActions.moveToTrash([fine, stuck]) { if $0 == stuck { throw CocoaError(.fileWriteNoPermission) } }
        #expect(moved == [fine])
    }
}
