import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import Vision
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

    /// The real Files page in an off-screen window, driven with NSEvents. Nothing here reads the user's folders.
    @MainActor private final class FilesPageHost {
        /// Records what a drag-out hands to AppKit instead of starting a real drag session.
        final class Host: NSHostingView<FilesPage> {
            var dragged: [URL] = []
            var session: NSDraggingSession?
            override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent, source: NSDraggingSource) -> NSDraggingSession {
                dragged = items.compactMap { ($0.item as? NSURL) as URL? }
                let session = NSDraggingSession()
                self.session = session
                return session
            }
        }

        let root: URL
        let model = NotchModel(open: CGSize(width: 640, height: 240))
        let shelf: ShelfModel
        let screenshots: ScreenshotModel
        let host: Host
        let window: NSWindow

        init(shelfFiles: [String] = [], missing: String? = nil, clips: [String] = [], shots: [String] = []) throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-tiles-\(UUID().uuidString)").resolvingSymlinksInPath()
            self.root = root
            let shotFolder = root.appendingPathComponent("shots"), clipFolder = root.appendingPathComponent("clips")
            for folder in [shotFolder, clipFolder] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            let store = CatNotchStore(directory: root.appendingPathComponent("store"), legacyDirectory: root.appendingPathComponent("legacy"))
            let files = (shelfFiles + [missing].compactMap { $0 }).map { root.appendingPathComponent($0) }
            for file in files { try Data("x".utf8).write(to: file) }
            store.addToShelf(files)
            if let missing { try FileManager.default.removeItem(at: root.appendingPathComponent(missing)) }
            for name in clips { try Data("x".utf8).write(to: clipFolder.appendingPathComponent(name)) }
            let mark = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            for name in shots {
                let file = shotFolder.appendingPathComponent(name)
                try Data("x".utf8).write(to: file)
                _ = mark.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, mark.count, 0, 0) }
            }
            shelf = ShelfModel(store: store)
            screenshots = ScreenshotModel(store: store, folder: shotFolder, clipFolder: clipFolder)
            model.screenshotsShowAll = !clips.isEmpty || !shots.isEmpty
            let size = model.screenshotsShowAll ? NotchLayout.screenshotsContent : NotchLayout.filesContent
            host = Host(rootView: FilesPage(model: model, shelf: shelf, screenshots: screenshots, targeted: false))
            window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            settle()
        }

        func close() {
            window.close()
            try? FileManager.default.removeItem(at: root)
        }

        func settle() { RunLoop.current.run(until: Date().addingTimeInterval(0.4)) }

        /// The AppKit mouse view of each tile, in reading order.
        var tiles: [NSView] {
            func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            return all(host).filter { String(describing: type(of: $0)) == "MouseView" }.sorted {
                let (a, b) = ($0.convert($0.bounds, to: nil), $1.convert($1.bounds, to: nil))
                return a.midY != b.midY ? a.midY > b.midY : a.minX < b.minX
            }
        }

        func centre(_ tile: Int) -> NSPoint {
            let frame = tiles[tile].convert(tiles[tile].bounds, to: nil)
            return NSPoint(x: frame.midX, y: frame.midY)
        }

        func event(_ type: NSEvent.EventType, _ point: NSPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }

        func click(_ point: NSPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) {
            window.sendEvent(event(.leftMouseDown, point, flags, clicks: clicks))
            window.sendEvent(event(.leftMouseUp, point, flags, clicks: clicks))
            settle()
        }

        /// Sends the click and returns the titles of the menu AppKit would open for it. NSView's own `rightMouseDown`
        /// (what the tile calls after selecting) is replaced for the length of the event, so nothing pops up on screen.
        func menu(on tile: Int, control: Bool = false) -> [String] {
            final class Box { var titles: [String] = [] }
            let box = Box()
            let method = class_getInstanceMethod(NSView.self, #selector(NSView.rightMouseDown(with:)))!
            let block: @convention(block) (NSView, NSEvent) -> Void = { view, event in
                nonisolated(unsafe) let (view, event) = (view, event)
                MainActor.assumeIsolated {
                    var next: NSView? = view
                    while let current = next {
                        if let menu = current.menu(for: event) { box.titles = menu.items.map(\.title).filter { !$0.isEmpty }; return }
                        next = current.superview
                    }
                }
            }
            let original = method_setImplementation(method, imp_implementationWithBlock(block))
            defer { method_setImplementation(method, original) }
            let point = centre(tile)
            window.sendEvent(event(control ? .leftMouseDown : .rightMouseDown, point, control ? .control : []))
            if control { window.sendEvent(event(.leftMouseUp, point, .control)) }
            settle()
            return box.titles
        }
    }

    @Test func rightClickOnAShelfTileOpensItsMenu() throws {
        let page = try FilesPageHost(shelfFiles: ["a.txt", "b.txt", "c.txt"], missing: "gone.txt")
        defer { page.close() }
        let ids = page.shelf.entries.map(\.id)
        let gone = try #require(page.shelf.entries.firstIndex { $0.url == nil })
        let real = page.shelf.entries.indices.filter { $0 != gone }

        let single = page.menu(on: real[0])
        print("shelf, one file:", single)
        for title in ["Open", "Open With", "Copy File Path", "Share…", "Pin", "Remove from Shelf"] { #expect(single.contains(title), "\(title)") }
        #expect(!single.contains("Locate File…"))
        #expect(page.shelf.selection.selected == [ids[real[0]]])

        page.click(page.centre(real[1]), .command)
        let both = page.menu(on: real[0]) // inside the selection: it stays, and the menu acts on all of it
        print("shelf, two selected:", both)
        #expect(page.shelf.selection.selected == [ids[real[0]], ids[real[1]]])
        for title in ["Open With", "Copy File Paths", "Share…", "Pin"] { #expect(both.contains(title), "\(title)") }

        let outside = page.menu(on: real[2]) // outside it: that tile alone is selected before the menu is built
        #expect(page.shelf.selection.selected == [ids[real[2]]])
        #expect(outside.contains("Copy File Path") && !outside.contains("Copy File Paths"))

        page.shelf.setPinned([page.shelf.entries[real[0]]], pinned: true)
        page.settle()
        #expect(page.menu(on: 0).contains("Unpin")) // pinned files move to the front

        let missing = page.menu(on: try #require(page.shelf.entries.firstIndex { $0.url == nil }))
        print("shelf, missing file:", missing)
        #expect(missing.first == "Locate File…")
        #expect(!missing.contains("Open With") && !missing.contains("Share…"))
    }

    @Test func rightClickOnAScreenshotTileOpensItsMenu() throws {
        let page = try FilesPageHost(clips: ["clip.png"], shots: ["shot.png", "rec.mov"])
        defer { page.close() }
        let names = page.screenshots.items.map(\.lastPathComponent)
        let clip = try #require(names.firstIndex(of: "clip.png"))
        let shot = try #require(names.firstIndex(of: "shot.png"))
        let video = try #require(names.firstIndex(of: "rec.mov"))

        let clipped = page.menu(on: clip)
        print("clipboard capture:", clipped)
        for title in ["Open With", "Copy as Image", "Extract Text (OCR)", "Save as File…", "Share…", "Pin"] { #expect(clipped.contains(title), "\(title)") }

        let saved = page.menu(on: shot)
        print("screenshot:", saved)
        #expect(saved.contains("Copy as Image") && saved.contains("Extract Text (OCR)") && !saved.contains("Save as File…"))

        let recording = page.menu(on: video)
        print("recording:", recording)
        #expect(recording.contains("Share…") && !recording.contains("Copy as Image") && !recording.contains("Extract Text (OCR)"))

        page.click(page.centre(clip), .command)
        let both = page.menu(on: clip)
        print("two selected:", both)
        for title in ["Open With", "Copy File Paths", "Share…", "Pin"] { #expect(both.contains(title), "\(title)") }
        for title in ["Copy as Image", "Extract Text (OCR)", "Save as File…"] { #expect(!both.contains(title), "\(title)") }
    }

    @Test func controlClickOnATileOpensItsMenuAndKeepsTheSelection() throws {
        let page = try FilesPageHost(shelfFiles: ["a.txt", "b.txt"])
        defer { page.close() }
        page.click(page.centre(0))
        page.click(page.centre(1), .command)

        #expect(page.menu(on: 0, control: true).contains("Copy File Paths"))
        #expect(page.shelf.selection.selected.count == 2)
    }

    @Test func shelfTileMouseGesturesStillReachTheTile() throws {
        let page = try FilesPageHost(shelfFiles: ["a.txt", "b.txt", "c.txt"], missing: "gone.txt")
        defer { page.close() }
        let ids = page.shelf.entries.map(\.id)
        let gone = try #require(page.shelf.entries.firstIndex { $0.url == nil })
        let real = page.shelf.entries.indices.filter { $0 != gone }

        page.click(page.centre(0))
        #expect(page.shelf.selection.selected == [ids[0]])
        page.click(page.centre(2), .shift)
        #expect(page.shelf.selection.selected == Set(ids[0...2]))
        page.click(page.centre(1), .command)
        #expect(page.shelf.selection.selected == [ids[0], ids[2]])

        // A double-click on the missing file runs the double-click action (which opens nothing) and not the select one.
        // AppKit gives a second click to the view that got the first, so send both.
        page.click(page.centre(gone))
        page.shelf.selection.clear()
        page.model.activeFilesSection = nil
        page.click(page.centre(gone), clicks: 2)
        #expect(page.model.activeFilesSection == .shelf)
        #expect(page.shelf.selection.selected.isEmpty)

        page.click(page.centre(real[0]))
        page.click(page.centre(real[2]), .command)
        let start = page.centre(real[0])
        // The tile starts its drag at 3pt, before the card's 4pt selection box: move as little as a real mouse does.
        let moved = NSPoint(x: start.x + 3.5, y: start.y)
        page.window.sendEvent(page.event(.leftMouseDown, start))
        page.window.sendEvent(page.event(.leftMouseDragged, moved))
        #expect(page.host.dragged.map(\.lastPathComponent).sorted() == [ids[0], ids[2]].map { ($0 as NSString).lastPathComponent }.sorted())
        FileDrag.shared.draggingSession(try #require(page.host.session), endedAt: .zero, operation: [])
        page.window.sendEvent(page.event(.leftMouseUp, moved))
        page.settle()
        #expect(page.shelf.selection.selected == [ids[0], ids[2]])

        // Hover shows the x button, which sits above the tile's mouse view and the menu and still gets its click.
        let frame = page.tiles[1].convert(page.tiles[1].bounds, to: nil)
        page.tiles[1].mouseEntered(with: page.event(.mouseMoved, page.centre(1)))
        page.settle()
        page.click(NSPoint(x: frame.maxX - 13.5, y: frame.maxY - 2.5))
        #expect(page.shelf.entries.map(\.id) == [ids[0]] + ids.dropFirst(2))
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

    /// A ClaudeModel whose every file is under a temp folder and whose alerts and Codex launch are stubbed.
    private final class Setup {
        let claude: ClaudeModel
        let root, claudeFile, antigravityFile, codexFile: URL
        var asked: [String] = []
        var declined: Set<AIApp> = []
        var codexOpened = 0

        @MainActor init(_ store: CatNotchStore, root: URL, configDir: URL? = nil) {
            self.root = root
            let config = configDir ?? root.appendingPathComponent("claude")
            claudeFile = config.appendingPathComponent("settings.json")
            antigravityFile = root.appendingPathComponent("gemini/hooks.json")
            codexFile = root.appendingPathComponent("codex/hooks.json")
            store.update { $0.claudeHooks.port = Int.random(in: 52000...60000) } // clear of a running app's
            claude = ClaudeModel(store: store, configDir: config, antigravityFile: antigravityFile, codexFile: codexFile,
                                 codexScript: root.appendingPathComponent("codex-hook"),
                                 antigravityDB: root.appendingPathComponent("none.db"), codexDB: root.appendingPathComponent("none.sqlite"))
            claude.confirmChange = { [unowned self] on, app in
                asked.append("\(app) \(on)")
                return !declined.contains(app)
            }
            claude.openCodexApp = { [unowned self] in codexOpened += 1; return true }
        }

        @MainActor func settle() async { await claude.switching?.value }

        /// Stops the server and removes the entries.
        @MainActor func tearDown() async {
            declined = []
            claude.setPrompts(matching: [])
            await settle()
            try? FileManager.default.removeItem(at: root)
        }

        func hasHook(_ file: URL) -> Bool { (try? String(contentsOf: file, encoding: .utf8))?.contains("hooks") == true }
    }

    @Test func setupSwitchesOnEveryTickedAgent() async throws {
        let (store, root) = try makeTempStore()
        let setup = Setup(store, root: root)

        setup.claude.setPrompts(matching: [.claude, .antigravity, .codex])
        await setup.settle()

        #expect(AIApp.allCases.allSatisfy { setup.claude.isOn($0) })
        #expect([setup.claudeFile, setup.antigravityFile, setup.codexFile].allSatisfy { setup.hasHook($0) })
        #expect(setup.codexOpened == 1)
        #expect(setup.claude.problem == nil)
        await setup.tearDown()
    }

    @Test func cancellingOneAgentInSetupDoesNotDropTheOthers() async throws {
        let (store, root) = try makeTempStore()
        let setup = Setup(store, root: root)
        setup.declined = [.antigravity]

        setup.claude.setPrompts(matching: [.claude, .antigravity, .codex])
        await setup.settle()

        #expect(setup.asked.count == 3)
        #expect(setup.claude.isOn(.claude))
        #expect(!setup.claude.isOn(.antigravity))
        #expect(!setup.hasHook(setup.antigravityFile))
        #expect(setup.claude.isOn(.codex))
        await setup.tearDown()
    }

    @Test func aFailingAgentInSetupIsStillReportedAfterTheOthers() async throws {
        let (store, root) = try makeTempStore()
        let blocker = root.appendingPathComponent("not-a-folder")
        try Data().write(to: blocker) // Claude's config folder is a file, so its write fails
        let setup = Setup(store, root: root, configDir: blocker)

        setup.claude.setPrompts(matching: [.claude, .antigravity, .codex])
        await setup.settle()

        #expect(!setup.claude.isOn(.claude))
        #expect(setup.claude.isOn(.antigravity))
        #expect(setup.claude.isOn(.codex))
        #expect(setup.claude.problem?.contains("not-a-folder/settings.json") == true)
        await setup.tearDown()
    }

    @Test func setupCanSwitchOneAgentOffAndAnotherOn() async throws {
        let (store, root) = try makeTempStore()
        let setup = Setup(store, root: root)
        setup.claude.setPrompts(matching: [.claude])
        await setup.settle()

        setup.claude.setPrompts(matching: [.antigravity, .codex])
        await setup.settle()

        #expect(!setup.claude.isOn(.claude))
        #expect(setup.claude.isOn(.antigravity))
        #expect(setup.claude.isOn(.codex))
        #expect(setup.claude.hookPort != 0)
        await setup.tearDown()
    }

    @Test func setupAgentStepShowsItsWholeHelpLineAndFits() throws {
        let size = OnboardingDraft.contentSize(for: .aiUsage, style: .black)
        let view = OnboardingView(model: NotchModel(open: size), initialDraft: OnboardingDraft(), detectedProviders: [], onChoosePhoto: { nil },
                                  onSkip: {}, onFinish: { _ in }, initialStep: .aiUsage)
            .foregroundStyle(.white).background(.black).environment(\.colorScheme, .dark)

        #expect(NSHostingView(rootView: view.frame(width: size.width)).fittingSize.height <= size.height)

        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 3
        let read = VNRecognizeTextRequest()
        try VNImageRequestHandler(cgImage: try #require(renderer.cgImage)).perform([read])
        let text = (read.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        #expect(text.contains("in Settings"), "read: \(text)")
    }

    @Test func welcomeShowsHomeForTheGlideAndCompletesOnce() throws {
        let (store, root) = try makeTempStore()
        defer { try? FileManager.default.removeItem(at: root) }
        // No screen has this ID, so the panel is never placed or drawn.
        let panel = NotchPanel(displayID: .max, data: store.data, focus: FocusModel(store: store), tasks: TaskModel(store: store),
                               nowPlaying: NowPlayingModel(store: store), agenda: AgendaModel(store: store), shelf: ShelfModel(store: store),
                               screenshots: ScreenshotModel(store: store, folder: root, clipFolder: root.appendingPathComponent("clips")), system: SystemModel(), usage: UsageModel(store: store),
                               claude: ClaudeModel(store: store), update: UpdateModel(store: store))
        var completions = 0
        panel.onWelcomeComplete = {
            completions += 1
            panel.setLaunchMode(.onboarding, draft: OnboardingDraft())
        }
        panel.setLaunchMode(.welcome)

        panel.model.onWelcomeBeginHome?()
        #expect(panel.model.welcomeTransitioningToHome)

        panel.model.onWelcomeComplete?()
        panel.model.onWelcomeComplete?() // Escape and the animation's own end can both arrive
        #expect(completions == 1)
        #expect(!panel.model.welcomeTransitioningToHome)
        panel.setLaunchMode(.idle)
    }

    @Test(arguments: [false, true]) func welcomeFinishesAfterTheGlideAndSkipEndsIt(clickDuringGlide: Bool) async throws {
        var began: Date?
        var ended: [Date] = []
        var endedBeforeClick = false
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 400, height: 240), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = WelcomeAnimationView(flavor: .mocha, coat: nil, closedHeight: 32, homePageSize: CGSize(width: 300, height: 100),
                                        targetFrame: CGRect(x: 10, y: 10, width: 68, height: 68), onBeginHomeTransition: {
            began = Date()
            guard clickDuringGlide else { return }
            // On the run loop, not the main queue or after a sleep: other tests spin a nested run loop, which would hold those
            // back while the glide plays on.
            RunLoop.main.perform { MainActor.assumeIsolated {
                endedBeforeClick = !ended.isEmpty
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    window.sendEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: 200, y: 120), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
            } }
        }, onComplete: { ended.append(Date()) })
        let shown = Date()
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.close() }

        var waited = 0
        while ended.isEmpty && waited < 400 { try await Task.sleep(for: .milliseconds(25)); waited += 1 }
        try await Task.sleep(for: .milliseconds(1300)) // past the glide's own end, which must not complete it again

        #expect(ended.count == 1)
        #expect(!endedBeforeClick)
        let end = try #require(ended.first), start = try #require(began)
        // Without a click: 2.3s, then the whole 1.05s glide. Load can only make that longer.
        if clickDuringGlide { #expect(end.timeIntervalSince(start) < 0.8) } else { #expect(end.timeIntervalSince(shown) >= 3.3) }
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

    @Test func calendarsAreReadOnlyWhileTheCalendarPageIsOnAndSettingsFollows() throws {
        let (store, root) = try makeTempStore { $0.showCalendar = false; $0.showReminders = false }
        defer { try? FileManager.default.removeItem(at: root) }
        var reads = 0
        // Access allowed, EventKit stood in for.
        let agenda = AgendaModel(store: store, status: { $0 == .event ? .fullAccess : .denied }, readCalendar: { _, _, _ in
            reads += 1
            return ([], [AgendaCalendar(id: "c", title: "Work", account: "iCloud", color: 0)])
        })
        #expect(agenda.calendars.isEmpty && reads == 0)
        store.update { $0.showCalendar = true }
        #expect(agenda.calendars.map(\.title) == ["Work"])
        store.update { $0.showCalendar = false }
        #expect(agenda.calendars.isEmpty)
    }

    @Test func theAISessionsPageIsTallEnoughForWhatItSays() throws {
        let (store, root) = try makeTempStore { $0.claudeHooks = ClaudeHooksSetting(enabled: false) }
        defer { try? FileManager.default.removeItem(at: root) }
        let claude = ClaudeModel(store: store)
        let size = claude.sessionsContent
        // The page at the width the Notch gives it, as tall as it would like to be.
        let page = ClaudeSessionsPage(claude: claude, accent: .white)
            .frame(width: size.width).fixedSize(horizontal: false, vertical: true)
        #expect(NSHostingView(rootView: page).fittingSize.height <= size.height)
    }

    /// A Settings sidebar row's content, beside a legacy scroller.
    private let searchRowWidth: CGFloat = 166

    @Test func everySearchResultShowsItsWholeTitleAndPlace() throws {
        let (store, root) = try makeTempStore { data in
            data.claudeHooks = ClaudeHooksSetting(enabled: true)
            data.showAiUsage = true
            data.aiConsent = true
        }
        defer { try? FileManager.default.removeItem(at: root) }
        // EventKit stood in for, so the Mac's own calendars are never read; one long name of the kind accounts have.
        let agenda = AgendaModel(store: store, status: { $0 == .event ? .fullAccess : .denied }, readCalendar: { _, _, _ in
            ([], [AgendaCalendar(id: "c", title: "someone.with.a.long.address@example.com", account: "Google", color: 0)])
        })
        let items = SettingsView(store: store, focus: FocusModel(store: store), agenda: agenda,
                                 usage: UsageModel(store: store), claude: ClaudeModel(store: store), update: UpdateModel(store: store)).searchItems
        #expect(items.count > 40)
        func size(_ view: some View) -> CGSize { NSHostingView(rootView: view).fittingSize }
        // What the icon and its gap take from the row.
        let lead = size(SettingsResultRow(item: SettingsItem(section: .general, title: "General"))).width - size(Text("General")).width
        func height(_ text: Text) -> CGFloat {
            size(text.frame(width: searchRowWidth - lead, alignment: .leading).fixedSize(horizontal: false, vertical: true)).height
        }
        let cut = items.filter { item in
            var whole = height(Text(item.title))
            if item.anchor != nil { whole += 1 + height(Text(item.path).font(.caption)) }
            return size(SettingsResultRow(item: item).frame(width: searchRowWidth)).height < whole - 0.5
        }
        #expect(cut.map { "\($0.title) | \($0.path)" } == [])
    }

    @Test func aHeadphoneNameStaysBesideTheCameraCutout() {
        let name = NSHostingView(rootView: ClosedHeadphones(name: "Someone's AirPods Pro Max")).fittingSize.width
        // Anything past the wing is drawn behind the camera.
        #expect(NotchLayout.closedInset + name <= NotchSize.wing)
    }

    /// A drag over a window that no mouse is making.
    private final class FakeDrag: NSObject, NSDraggingInfo {
        let draggingDestinationWindow: NSWindow?
        let draggingLocation: NSPoint
        let draggingPasteboard = NSPasteboard.withUniqueName()
        @MainActor init(_ window: NSWindow, at point: NSPoint) {
            draggingDestinationWindow = window
            draggingLocation = point
            draggingPasteboard.setString("desk", forType: .string)
        }
        var draggingSourceOperationMask: NSDragOperation { [.copy, .move] }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        var draggingSequenceNumber: Int { 1 }
        var draggingFormation: NSDraggingFormation = .none
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func resetSpringLoading() {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                    searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    }

    @Test func aPageDraggedOutOfTheSettingsListGoesBackOnRelease() async throws {
        let saved = NotchPage.reorderableDefaultOrder
        var dragging: NotchPage? = .desk
        var order = saved
        var restore: Task<Void, Never>?
        let row = Color.gray.frame(width: 200, height: 40).onDrop(of: [.plainText], delegate: NotchPageDropDelegate(
            target: .reminders,
            draggingPage: Binding(get: { dragging }, set: { dragging = $0 }),
            pageOrder: Binding(get: { order }, set: { order = $0 }),
            restore: Binding(get: { restore }, set: { restore = $0 }),
            saved: { saved },
            onCommit: { _ in }
        ))
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 200, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: row)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let target = try #require(all(host).first { !$0.registeredDraggedTypes.isEmpty })
        let drag = FakeDrag(window, at: NSPoint(x: 100, y: 20))
        defer { drag.draggingPasteboard.releaseGlobally() }

        _ = target.draggingEntered(drag)
        _ = target.draggingUpdated(drag)
        #expect(order != saved) // the preview
        target.draggingExited(drag)
        for _ in 0..<100 where restore == nil { try await Task.sleep(for: .milliseconds(10)) }
        await restore?.value
        #expect(order == saved)
        #expect(dragging == nil)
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
