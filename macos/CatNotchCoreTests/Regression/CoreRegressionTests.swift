import CoreGraphics
import Foundation
import Testing
@testable import CatNotchCore

@MainActor
@Suite(.serialized, .tags(.regression))
struct CoreRegressionTests {
    // MARK: - 1. Subagent / non-parent events do not mark parent session done

    @Test func nonParentCompletionDoesNotMarkWorkingParentSessionDone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let sessions = ClaudeSessions(configDir: root, alive: { _ in false })

        // Parent session starts working.
        let started = sessions.seen([
            "hook_event_name": "UserPromptSubmit",
            "session_id": "parent-session",
            "cwd": "/tmp/parent",
        ])
        #expect(!started)
        #expect(sessions.list.first(where: { $0.id == "parent-session" })?.state == .working)
        #expect(!sessions.done.contains("parent-session"))

        // A tool completion or Stop on an unrelated/subagent session must not mark parent-session done.
        let postTool = sessions.seen([
            "hook_event_name": "PostToolUse",
            "session_id": "parent-session",
            "tool_name": "Agent",
        ])
        #expect(!postTool)
        #expect(!sessions.done.contains("parent-session"))
        #expect(sessions.list.first(where: { $0.id == "parent-session" })?.state == .working)

        let unstartedStop = sessions.seen([
            "hook_event_name": "Stop",
            "session_id": "subagent-session",
        ])
        #expect(!unstartedStop)
        #expect(!sessions.done.contains("subagent-session"))
        #expect(!sessions.done.contains("parent-session"))
        #expect(sessions.list.first(where: { $0.id == "parent-session" })?.state == .working)
    }

    // MARK: - 2. Update checks respect UpdateFrequency across wake, clock change, offline/online, and restart

    @Test func updateSchedulerRespectsFrequencyAcrossWakeClockConnectivityAndRestart() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeDir = root.appendingPathComponent("CatNotch")
        let legacyDir = root.appendingPathComponent("DeskNotch")

        var currentNow = Date(timeIntervalSince1970: 1_790_000_000)
        var fetchCount = 0

        let store1 = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
        store1.update {
            $0.updateFrequency = .weekly
            $0.lastUpdateCheck = currentNow.addingTimeInterval(-3600) // 1 hour ago (< 7 days)
        }

        let scheduler1 = UpdateScheduler(
            store: store1,
            clock: UpdateClock(now: { currentNow }, sleep: { _ in try await Task.sleep(for: .seconds(60)) }),
            isOnline: true,
            fetcher: {
                fetchCount += 1
                return .upToDate(version: "2.0.0")
            }
        )

        scheduler1.startAutomatic(initialDelay: 0)
        await Task.yield()
        #expect(fetchCount == 0)

        // Sleep/wake and clock change within weekly window must not trigger a check.
        scheduler1.handleSystemWake()
        await Task.yield()
        scheduler1.handleSystemClockChanged()
        await Task.yield()
        #expect(fetchCount == 0)

        // Advance past 7 days while offline -> skips network fetch and records offline failure.
        currentNow = currentNow.addingTimeInterval(7 * 24 * 3600)
        scheduler1.handleConnectivityChanged(isOnline: false)
        scheduler1.handleSystemWake()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(fetchCount == 0)
        #expect(scheduler1.state == .checkFailed)

        // Connectivity restored -> overdue check runs and persists lastUpdateCheck.
        scheduler1.handleConnectivityChanged(isOnline: true)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(fetchCount == 1)
        #expect(scheduler1.state == .upToDate)
        scheduler1.stopAutomatic()

        // Restart persistence: new store & scheduler see the updated lastUpdateCheck and skip due check.
        let store2 = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
        #expect(store2.data.updateFrequency == .weekly)
        #expect(store2.data.lastUpdateCheck == currentNow)

        let scheduler2 = UpdateScheduler(
            store: store2,
            clock: UpdateClock(now: { currentNow.addingTimeInterval(60) }, sleep: { _ in try await Task.sleep(for: .seconds(60)) }),
            isOnline: true,
            fetcher: {
                fetchCount += 1
                return .upToDate(version: "2.0.0")
            }
        )
        await scheduler2.evaluateAndSchedule(trigger: .launch)
        #expect(fetchCount == 1)
    }

    // MARK: - 3. Unreadable (0o000) and symlinked settings.json preserved without corruption

    @Test func unreadableAndSymlinkedSettingsPreservedWithoutCorruption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        // 0o000 unreadable file
        let unreadable = root.appendingPathComponent("unreadable.json")
        let original = Data(#"{"model":"keep"}"#.utf8)
        try original.write(to: unreadable)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }

        #expect(throws: (any Error).self) {
            try ClaudeSettingsFile.edit(unreadable, add: true, port: 47821, token: "tok")
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path)
        #expect(try Data(contentsOf: unreadable) == original)

        // Relative symlink
        let realTarget = root.appendingPathComponent("dotfiles/settings.json")
        try fm.createDirectory(at: realTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"theme":"dark"}"#.utf8).write(to: realTarget)
        let relLink = root.appendingPathComponent("rel-settings.json")
        try fm.createSymbolicLink(atPath: relLink.path, withDestinationPath: "dotfiles/settings.json")
        try ClaudeSettingsFile.edit(relLink, add: true, port: 47821, token: "tok")
        #expect((try fm.attributesOfItem(atPath: relLink.path)[.type] as? FileAttributeType) == .typeSymbolicLink)
        let relJSON = try JSONSerialization.jsonObject(with: Data(contentsOf: realTarget)) as? [String: Any]
        #expect(relJSON?["theme"] as? String == "dark")
        #expect(relJSON?["hooks"] != nil)

        // Dangling symlink creates target while keeping symlink
        let danglingTarget = root.appendingPathComponent("dotfiles/new-settings.json")
        let danglingLink = root.appendingPathComponent("dangling-settings.json")
        try fm.createSymbolicLink(at: danglingLink, withDestinationURL: danglingTarget)
        try ClaudeSettingsFile.edit(danglingLink, add: true, port: 47821, token: "tok")
        #expect((try fm.attributesOfItem(atPath: danglingLink.path)[.type] as? FileAttributeType) == .typeSymbolicLink)
        #expect(fm.fileExists(atPath: danglingTarget.path))

        // Symlink loop is rejected without replacing the link
        let loopA = root.appendingPathComponent("loop-a.json")
        let loopB = root.appendingPathComponent("loop-b.json")
        try fm.createSymbolicLink(at: loopA, withDestinationURL: loopB)
        try fm.createSymbolicLink(at: loopB, withDestinationURL: loopA)
        #expect(throws: (any Error).self) {
            try ClaudeSettingsFile.edit(loopA, add: true, port: 47821, token: "tok")
        }
        #expect((try fm.attributesOfItem(atPath: loopA.path)[.type] as? FileAttributeType) == .typeSymbolicLink)
    }

    // MARK: - 4. NowPlayingTracker bridges brief nil gaps & NowPlayingRestartPolicy resets after 60s

    @Test func nowPlayingTrackerBridgesBriefNilGapsAndRestartPolicyResetsAfter60s() {
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        let track1 = NowPlaying(
            sourceAppId: "com.apple.Music",
            title: "Song A",
            artist: "Artist",
            album: "Album",
            isPlaying: true,
            elapsed: 10,
            timestamp: t0,
            duration: 180,
            artwork: nil
        )
        let track2 = NowPlaying(
            sourceAppId: "com.apple.Music",
            title: "Song B",
            artist: "Artist",
            album: "Album",
            isPlaying: true,
            elapsed: 0,
            timestamp: t0.addingTimeInterval(1.5),
            duration: 200,
            artwork: nil
        )

        var tracker = NowPlayingTracker()
        tracker.update(with: track1, at: t0)
        // Brief nil gap (< hideGrace = 2s) keeps track visible.
        tracker.update(with: nil, at: t0.addingTimeInterval(0.5))
        #expect(tracker.current(at: t0.addingTimeInterval(1.2))?.title == "Song A")
        // Next autoplay song clears missingSince.
        tracker.update(with: track2, at: t0.addingTimeInterval(1.5))
        #expect(tracker.current(at: t0.addingTimeInterval(1.5))?.title == "Song B")
        // A nil gap >= hideGrace (2s) expires the track.
        tracker.update(with: nil, at: t0.addingTimeInterval(2.0))
        #expect(tracker.current(at: t0.addingTimeInterval(4.0)) == nil)

        // Restart policy: 2 quick exits allowed, 3rd blocked; 60s healthy uptime resets counter.
        var policy = NowPlayingRestartPolicy()
        let r1 = policy.shouldRestart(after: .seconds(5))
        let r2 = policy.shouldRestart(after: .seconds(5))
        let r3 = policy.shouldRestart(after: .seconds(60))
        let r4 = policy.shouldRestart(after: .seconds(5))
        let r5 = policy.shouldRestart(after: .seconds(5))
        #expect(r1)
        #expect(r2)
        #expect(r3)
        #expect(r4)
        #expect(!r5)
    }

    // MARK: - 5. MultiDisplayCoordinator monitor connect/disconnect & droppedActiveExternalSession

    @Test func multiDisplayCoordinatorRecoveryAndDroppedActiveExternalSession() {
        var coordinator = MultiDisplayCoordinator()

        let plan = coordinator.reconcileFocus(
            wantedByDisplay: [1: false, 2: true],
            independentMode: true
        )
        #expect(plan.acquireDisplayID == 2)
        #expect(plan.shouldCapturePreviousFrontApp)
        #expect(coordinator.activeDisplayID == 2)
        #expect(coordinator.hasCapturedExternalApp)

        // Disconnecting display 2 drops active external session and clears captured flag.
        let syncDisconnect = coordinator.sync(targetDisplays: [1], primaryDisplay: 1)
        #expect(syncDisconnect.droppedActiveExternalSession)
        #expect(coordinator.activeDisplayID == nil)
        #expect(!coordinator.hasCapturedExternalApp)

        // Reconnecting display 2 allows clean re-acquisition without stale state.
        let syncReconnect = coordinator.sync(targetDisplays: [1, 2], primaryDisplay: 1)
        #expect(!syncReconnect.droppedActiveExternalSession)
        let reacquire = coordinator.reconcileFocus(
            wantedByDisplay: [1: false, 2: true],
            independentMode: true
        )
        #expect(reacquire.acquireDisplayID == 2)
        #expect(reacquire.shouldCapturePreviousFrontApp)
    }

    // MARK: - 6. CatNotchStore restart preserves all preferences

    @Test func storeRestartPreservesPreferences() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let dir = root.appendingPathComponent("CatNotch")
        let legacy = root.appendingPathComponent("DeskNotch")

        let customHomeOrder: [HomeTile] = [.tasks, .usage, .music]
        let hooksSetting = ClaudeHooksSetting(
            enabled: true,
            token: "pref-token",
            port: 49123,
            sound: "Ping",
            antigravity: true,
            antigravitySound: "Pop",
            codex: true,
            codexSound: "Tink"
        )

        let store = CatNotchStore(directory: dir, legacyDirectory: legacy)
        store.update {
            $0.displaySelection = .chosen(42)
            $0.homeOrder = customHomeOrder
            $0.showDesk = false
            $0.showFiles = false
            $0.claudeHooks = hooksSetting
            $0.updateFrequency = .weekly
            $0.externalBarWidth = 264
        }

        let reloaded = CatNotchStore(directory: dir, legacyDirectory: legacy)
        #expect(reloaded.data.displaySelection == .chosen(42))
        #expect(reloaded.data.homeOrder == HomeTileOrder.normalize(customHomeOrder))
        #expect(reloaded.data.pagesOff == [.desk, .files])
        #expect(NotchPage.shown(calendar: true, off: reloaded.data.pagesOff) == [.home, .calendar, .reminders, .claude])
        #expect(reloaded.data.claudeHooks == hooksSetting)
        #expect(reloaded.data.updateFrequency == .weekly)
        #expect(reloaded.data.externalBarWidth == 264)
    }

    // MARK: - 7. NotchKeys.escapeAction priority order

    @Test func notchKeysEscapeActionPriorityOrder() {
        #expect(NotchKeys.escapeAction(draggingTile: true, typing: true, peeking: true) == .cancelTileDrag)
        #expect(NotchKeys.escapeAction(draggingTile: false, typing: true, peeking: true) == .blurTextField)
        #expect(NotchKeys.escapeAction(draggingTile: false, typing: false, peeking: true) == .dismissPeek)
        #expect(NotchKeys.escapeAction(draggingTile: false, typing: false, peeking: false) == .closeNotch)
    }

    // MARK: - 8. ForegroundState Ghostty split-window fullscreen & isTerminalInFront vs .vscode

    @Test func foregroundStateGhosttySplitFullscreenAndTerminalVsVSCode() {
        let display = DisplayBounds(id: 1, bounds: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 37)
        let pid: Int32 = 4242
        let splitWindows = [
            // Tab bar window at top below notch
            WindowInfo(pid: pid, layer: 0, bounds: CGRect(x: 0, y: 37, width: 1512, height: 32)),
            // Content window filling the rest of the display
            WindowInfo(pid: pid, layer: 0, bounds: CGRect(x: 0, y: 69, width: 1512, height: 913)),
        ]

        let fg = ForegroundState.detect(
            pid: pid,
            bundle: "com.mitchellh.ghostty",
            windows: splitWindows,
            displays: [display],
            mainDisplay: 1
        )
        #expect(fg.fullscreen)
        #expect(fg.hides(display: 1))
        #expect(fg.isTerminalInFront(for: .cli))
        #expect(!fg.isTerminalInFront(for: .vscode))
    }
}
