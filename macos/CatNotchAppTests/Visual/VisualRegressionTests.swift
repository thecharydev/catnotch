import AppKit
import Foundation
import SwiftUI
import Testing
@testable import CatNotch
@testable import CatNotchCore

@Suite(.tags(.visual))
@MainActor
struct VisualRegressionTests {
    // MARK: - Isolated Test Harness

    private struct Harness {
        let root: URL
        let store: CatNotchStore
        let focus: FocusModel
        let tasks: TaskModel
        let nowPlaying: NowPlayingModel
        let agenda: AgendaModel
        let shelf: ShelfModel
        let screenshots: ScreenshotModel
        let system: SystemModel
        let usage: UsageModel
        let claude: ClaudeModel
        let update: UpdateModel
        let model: NotchModel

        @MainActor init(configure: (inout StoreData) -> Void = { _ in }) {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("catnotch-visual-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            self.root = root

            let store = CatNotchStore(
                directory: root.appendingPathComponent("store", isDirectory: true),
                legacyDirectory: root.appendingPathComponent("legacy", isDirectory: true)
            )
            // Keep models offline, deterministic, and isolated from host services.
            store.update { data in
                data.showMusic = false
                data.claudeHooks = ClaudeHooksSetting(enabled: false)
                data.hasCompletedWelcome = true
                data.showCalendar = false
                data.showReminders = false
                configure(&data)
            }
            self.store = store
            self.focus = FocusModel(store: store)
            self.tasks = TaskModel(store: store)
            self.nowPlaying = NowPlayingModel(store: store)
            self.agenda = AgendaModel(store: store)
            self.shelf = ShelfModel(store: store)
            // Never the user's own folders: a scan also deletes old clipboard captures.
            self.screenshots = ScreenshotModel(store: store, folder: root.appendingPathComponent("shots", isDirectory: true),
                                               clipFolder: root.appendingPathComponent("clips", isDirectory: true))
            self.system = SystemModel()
            self.usage = UsageModel(store: store)
            self.claude = ClaudeModel(store: store)
            self.update = UpdateModel(store: store)

            let openSize = NotchLayout.open(
                content: NotchLayout.homeContent(tiles: [NotchLayout.timeWidth], nextEvent: false),
                closedHeight: 32
            )
            let model = NotchModel(open: openSize)
            model.cutout = 180
            model.closedClock = false
            model.closedCompanion = true
            model.showMusic = false
            model.flavor = Flavor.mocha
            model.character = CompanionCharacter.catppuccin
            model.accentCharacter = CompanionCharacter.catppuccin
            // Fixed month in the past so "today" highlight never shifts across calendar days.
            model.calendarMonth = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2025, month: 1, day: 1))!
            self.model = model
        }

        func cleanup() {
            try? FileManager.default.removeItem(at: root)
        }

        func makeNotchView() -> NotchView {
            NotchView(
                model: model,
                focus: focus,
                tasks: tasks,
                nowPlaying: nowPlaying,
                agenda: agenda,
                shelf: shelf,
                screenshots: screenshots,
                system: system,
                usage: usage,
                claude: claude,
                update: update
            )
        }
    }

    // MARK: - Collapsed Notch & Balanced Glance

    @Test func collapsedHardwareNotch() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = false
        h.model.cutout = 180
        h.model.closedCompanion = true
        h.model.closedClock = false

        let size = CGSize(width: 280, height: 38)
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "collapsed-hardware-notch", size: size)
    }

    @Test func collapsedExternalCompactPill() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = false
        h.model.cutout = 0
        h.model.externalBarLayout = .compactPill
        h.model.externalBarWidth = 220
        h.model.closedCompanion = true
        h.model.closedClock = false

        let size = CGSize(width: 220, height: 34)
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "collapsed-external-compact-pill", size: size)
    }

    @Test func collapsedExternalBalancedGlance() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = false
        h.model.cutout = 0
        h.model.externalBarLayout = .balancedGlance
        h.model.externalBarWidth = 420
        h.focus.toggle() // Running focus phase avoids wall-clock dependency.

        let bar = BalancedGlanceBar(
            model: h.model,
            claude: h.claude,
            focus: h.focus,
            nowPlaying: h.nowPlaying,
            agenda: h.agenda,
            shelf: h.shelf,
            system: h.system,
            accent: Color(hex: h.model.accent),
            reduceMotion: true
        )
        .padding(.horizontal, 12)
        .frame(width: 420, height: 34)
        .background(Color(hex: Flavor.mocha.base))

        SnapshotEngine.assertSnapshot(bar, named: "collapsed-external-balanced-glance", size: CGSize(width: 420, height: 34))
    }

    // MARK: - Expanded Home: Flavors & Companions

    @Test func expandedHomeFlavors() {
        for flavor in Flavor.allCases {
            let h = Harness { data in
                data.tasks = [
                    StoreTask(id: "t1", label: "Review PR #42", done: false, due: nil),
                    StoreTask(id: "t2", label: "Ship CatNotch tests", done: true, due: nil)
                ]
            }
            defer { h.cleanup() }
            h.model.isOpen = true
            h.model.page = .desk
            h.model.flavor = flavor
            h.model.style = .transparent

            let size = CGSize(width: 480, height: 220)
            SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "home-flavor-\(flavor.rawValue)", size: size)
        }
    }

    @Test func expandedHomeCompanions() {
        let companions: [CompanionCharacter] = [.catppuccin, .cat, .claude, .ghost]
        for character in companions {
            let view = ZStack {
                Color(hex: Flavor.mocha.base)
                CompanionStill(character: character, flavor: .mocha, size: 72)
            }
            let size = CGSize(width: 120, height: 120)
            SnapshotEngine.assertSnapshot(view, named: "home-companion-\(character.rawValue)", size: size)
        }
    }

    // MARK: - Notch Sections

    @Test func sectionFocusAndTasks() {
        let h = Harness { data in
            data.tasks = [
                StoreTask(id: "1", label: "Write snapshot tests", done: false, due: "2025-01-15"),
                StoreTask(id: "2", label: "Verify Swift 6 concurrency", done: true, due: nil),
                StoreTask(id: "3", label: "Long task label that tests truncation and wrapping behavior inside the tasks list", done: false, due: nil)
            ]
        }
        defer { h.cleanup() }
        h.model.isOpen = true
        h.model.page = .desk

        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "section-focus-tasks", size: CGSize(width: 540, height: 230))
    }

    @Test func sectionCalendarAndReminders() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = true
        h.model.page = .calendar
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "section-calendar-empty", size: CGSize(width: 540, height: 260))

        h.model.page = .reminders
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "section-reminders-empty", size: CGSize(width: 520, height: 230))
    }

    @Test func sectionFilesShelf() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = true
        h.model.page = .files
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "section-files-empty", size: CGSize(width: 540, height: 230))
    }

    @Test func sectionAISessionsEmpty() {
        let h = Harness()
        defer { h.cleanup() }
        h.model.isOpen = true
        h.model.page = .claude
        SnapshotEngine.assertSnapshot(h.makeNotchView(), named: "section-ai-sessions-empty", size: CGSize(width: 540, height: 220))
    }

    @Test func sectionAIUsageStates() {
        // Consent prompt state
        let consentHarness = Harness { data in
            data.showAiUsage = true
            data.aiConsent = nil
        }
        defer { consentHarness.cleanup() }
        let consentTile = UsageTile(usage: consentHarness.usage, room: NotchLayout.usageMessageWidth)
            .padding(12)
            .background(Color(hex: Flavor.mocha.base))
        SnapshotEngine.assertSnapshot(consentTile, named: "usage-tile-consent", size: CGSize(width: 260, height: 140))

        // Loading / awaiting first reading state
        let loadingHarness = Harness { data in
            data.showAiUsage = true
            data.aiConsent = true
            data.usageRings = true
        }
        defer { loadingHarness.cleanup() }
        let loadingTile = UsageTile(usage: loadingHarness.usage, room: NotchLayout.usageMessageWidth)
            .padding(12)
            .background(Color(hex: Flavor.mocha.base))
        SnapshotEngine.assertSnapshot(loadingTile, named: "usage-tile-loading-rings", size: CGSize(width: 260, height: 140))
    }

    // MARK: - Notifications & Approval Panels

    @Test func claudeStripQuestionAndPermission() {
        let h = Harness()
        defer { h.cleanup() }
        let accent = Color(hex: h.model.accent)

        let question = ClaudeQuestion(
            question: "Which test strategy should we use for visual snapshots?",
            header: "Snapshot Strategy",
            multiSelect: false,
            options: [
                ClaudeQuestion.Option(label: "ImageRenderer 2x", description: "Deterministic SwiftUI rendering in sRGB"),
                ClaudeQuestion.Option(label: "Pixel Diff", description: "Highlight changed pixels in magenta")
            ]
        )
        let questionRequest = ClaudeRequest(
            id: "req-question-1",
            sessionId: "sess-1",
            project: "catNotch",
            kind: .question([question]),
            always: false,
            app: .claude
        )
        let questionStrip = ClaudeStrip(
            request: questionRequest,
            count: 2,
            accent: accent,
            claude: h.claude,
            displayID: 0,
            open: .constant(true),
            shut: .constant(false)
        )
        .padding(10)
        .background(Color(hex: Flavor.mocha.base))

        SnapshotEngine.assertSnapshot(questionStrip, named: "claude-strip-question-card", size: CGSize(width: 440, height: 220))

        let permissionRequest = ClaudeRequest(
            id: "req-perm-1",
            sessionId: "sess-1",
            project: "catNotch-very-long-workspace-name",
            kind: .permission(tool: "Bash", text: "xcodebuild test -project macos/CatNotch.xcodeproj -scheme CatNotch"),
            always: true,
            app: .claude
        )
        let permissionStrip = ClaudeStrip(
            request: permissionRequest,
            count: 1,
            accent: accent,
            claude: h.claude,
            displayID: 0,
            open: .constant(false),
            shut: .constant(false)
        )
        .padding(10)
        .background(Color(hex: Flavor.mocha.base))

        SnapshotEngine.assertSnapshot(permissionStrip, named: "claude-strip-permission", size: CGSize(width: 440, height: 110))
    }

    @Test func claudeFinishedBannerParentVsSubagent() {
        let h = Harness()
        defer { h.cleanup() }
        let accent = Color(hex: h.model.accent)

        let parentBanner = ClaudeFinishedBanner(
            banner: AgentCompletionBanner(
                id: "parent-1",
                kind: .parent,
                accent: .success,
                title: "CatNotch",
                subtitle: nil,
                providerLabel: "Claude",
                app: .claude,
                autoDismissAfter: 2.0,
                rootSessionId: "parent-1"
            ),
            claude: h.claude
        )
            .frame(width: 280, height: NotchLayout.claudeFinished)
            .background(Color(hex: Flavor.mocha.base))
        SnapshotEngine.assertSnapshot(parentBanner, named: "claude-finished-parent", size: CGSize(width: 280, height: 48))

        let subagentBanner = ClaudeFinishedBanner(
            banner: AgentCompletionBanner(
                id: "subagent-1",
                kind: .subagent(count: 2),
                accent: .muted,
                title: "2 subagents",
                subtitle: nil,
                providerLabel: "Claude",
                app: .claude,
                autoDismissAfter: 1.5,
                rootSessionId: "parent-1"
            ),
            claude: h.claude
        )
            .frame(width: 280, height: NotchLayout.claudeFinished)
            .background(Color(hex: Flavor.mocha.base))
        SnapshotEngine.assertSnapshot(subagentBanner, named: "claude-finished-subagent", size: CGSize(width: 280, height: 48))
    }

    // MARK: - Onboarding & Settings

    @Test func onboardingFlowSteps() {
        let h = Harness()
        defer { h.cleanup() }

        let onboarding = OnboardingView(
            model: h.model,
            initialDraft: OnboardingDraft(),
            detectedProviders: [.claude, .codex],
            onChoosePhoto: { nil },
            onSkip: {},
            onFinish: { _ in }
        )
        .background(Color(hex: Flavor.mocha.base))

        let size = OnboardingDraft.contentSize(for: .features, style: .black)
        SnapshotEngine.assertSnapshot(onboarding, named: "onboarding-features", size: size)
    }

    @Test func settingsOpensOnTheRequestedPageTheFirstTime() {
        let h = Harness()
        defer { h.cleanup() }
        let route = SettingsRoute()
        route.page = .updates // asked for before the window has ever been shown

        let view = SettingsView(store: h.store, focus: h.focus, agenda: h.agenda, usage: h.usage, claude: h.claude, update: h.update, route: route)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        #expect(route.page == nil) // taken, so the same page can be asked for again
    }

    @Test func settingsWindowGeneral() {
        let h = Harness()
        defer { h.cleanup() }

        let view = SettingsView(
            store: h.store,
            focus: h.focus,
            agenda: h.agenda,
            usage: h.usage,
            claude: h.claude,
            update: h.update
        )
        SnapshotEngine.assertSnapshot(view, named: "settings-window-general", size: CGSize(width: 680, height: 520))
    }

    /// The rows alone: `ImageRenderer` cannot draw the split view and list around them.
    @Test func settingsSearchResults() {
        let rows = VStack(alignment: .leading, spacing: 10) {
            SettingsResultRow(item: SettingsItem(section: .general, title: "General"))
            SettingsResultRow(item: SettingsItem(section: .general, group: "Startup", title: "Open at login", anchor: "Startup/Open at login"))
            SettingsResultRow(item: SettingsItem(section: .usage, group: "Codex", title: "Show Codex sessions, approvals and questions on the Notch", anchor: "Codex/prompts"))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.15))
        SnapshotEngine.assertSnapshot(rows, named: "settings-search-results", size: CGSize(width: 215, height: 150))
    }
}
