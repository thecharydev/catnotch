import AppKit
import Carbon.HIToolbox
import CatNotchCore

/// Invisible 1×1 panel owned by `NotchController` to steal key status away from a Notch panel
/// without calling `orderOut` on it, avoiding close-animation interruptions or multi-Space hiccups.
private final class KeyHandoffPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// One Notch panel per target display, hidden on a display a fullscreen app fills.
/// Everything is event driven: pointer monitors, screen changes, app and Space switches. No polling timer.
@MainActor
final class NotchController {
    private var selection: DisplaySelection { didSet { sync() } }

    private let store: CatNotchStore
    private let focus: FocusModel
    private let tasks: TaskModel
    private let nowPlaying: NowPlayingModel
    private let agenda: AgendaModel
    private let shelf: ShelfModel
    private let screenshots: ScreenshotModel
    private let system: SystemModel
    private let usage: UsageModel
    private let claude: ClaudeModel
    private let update: UpdateModel
    private var panels: [UInt32: NotchPanel] = [:]
    private var coordinator = MultiDisplayCoordinator()
    private var previousFrontApp: NSRunningApplication?
    private var isTransferringFocus = false
    private var foreground: ForegroundState?
    private var dragEscapeKey: GlobalShortcut?
    private var launchMode: LaunchMode

    private lazy var keyHandoffPanel: KeyHandoffPanel = {
        let p = KeyHandoffPanel(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.alphaValue = 0
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        return p
    }()

    init(store: CatNotchStore, focus: FocusModel, tasks: TaskModel, nowPlaying: NowPlayingModel, agenda: AgendaModel, shelf: ShelfModel, screenshots: ScreenshotModel, system: SystemModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel, initialLaunchMode: LaunchMode = .idle) {
        self.store = store
        self.focus = focus
        self.tasks = tasks
        self.nowPlaying = nowPlaying
        self.agenda = agenda
        self.shelf = shelf
        self.screenshots = screenshots
        self.system = system
        self.usage = usage
        self.claude = claude
        self.update = update
        self.launchMode = initialLaunchMode
        selection = store.data.displaySelection
        // Update panels synchronously when requests or finished state change so SwiftUI never renders an intermediate frame.
        claude.onWaitingChange = { [weak self] in
            guard let self else { return }
            if self.claude.requests.isEmpty && self.claude.finished == nil {
                self.coordinator.clearPeekingDisplay()
            }
            self.panels.values.forEach { $0.update(reconcileFocus: false) }
            self.reconcileAllFocus()
        }
        // Settings changes the rule through the store; every Notch follows live. Lives as long as the app.
        var lastPromptDisplay = store.data.agentNotificationDisplay
        var lastIndependent = store.data.independentDisplayInteraction
        _ = store.observe { [weak self] data in MainActor.assumeIsolated { // other settings share the store: only a real change re-syncs
            guard let self else { return }
            if data.displaySelection != self.selection { self.selection = data.displaySelection }
            let multiDisplayChanged = data.agentNotificationDisplay != lastPromptDisplay || data.independentDisplayInteraction != lastIndependent
            lastPromptDisplay = data.agentNotificationDisplay
            lastIndependent = data.independentDisplayInteraction
            self.panels.values.forEach { $0.apply(data) } // the look changed in Settings
            if multiDisplayChanged {
                self.panels.values.forEach { $0.update(reconcileFocus: false) }
                self.reconcileAllFocus()
            }
            self.applyForeground() // Hide in fullscreen may have changed
        } }
        // Monitors live as long as the app. Global sees moves over other apps (panels ignore the mouse), local over ours.
        // A file dragged toward the Notch opens it on Files, so it can take the drop (drags send no mouse moved events).
        let press: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pressed() } }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: press)
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in press(event); return event }
        let release: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.mouseReleased() } }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp, handler: release)
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { event in release(event); return event }
        NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved(dragging: true) } }
        NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in MainActor.assumeIsolated { self?.pointerMoved() }; return event }

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = Int(event.keyCode), flags = event.modifierFlags // NSEvent itself is not Sendable
            return MainActor.assumeIsolated { self?.keyDown(code: code, flags: flags) == true } ? nil : event
        }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(); self?.refreshForeground() }
        }
        // A fullscreen app lives in its own Space, so entering or leaving one switches the Space or the active app.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                if let pid {
                    self.panels.values.forEach { $0.externalAppActivated(pid: pid) }
                }
                self.refreshForegroundAfterTransition()
            }
        }
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshForegroundAfterTransition()
            }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.claude.ensureListenerRunningOnWake()
            }
        }
        sync()
        refreshForeground()
    }

    /// The drag pasteboard as it was at the last mouse press. A drag that carries files changes it (the source app
    /// writes it when the drag starts) and leaves file URLs on it; the pasteboard alone would still hold the last drag's.
    private let dragBoard = NSPasteboard(name: .drag)
    private var boardAtPress = NSPasteboard(name: .drag).changeCount

    private func pressed() { boardAtPress = dragBoard.changeCount }

    private func mouseReleased() {
        panels.values.forEach { $0.clearStaleFileDrag() }
    }

    private func pointerMoved(dragging: Bool = false) {
        let cursor = NSEvent.mouseLocation
        if !dragging, !panels.values.contains(where: { $0.fastShouldHandlePointer(dragging: false, cursor: cursor) }) {
            return
        }
        let files = dragging && dragBoard.changeCount != boardAtPress
            && dragBoard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        panels.values.forEach { $0.update(fileDrag: files, reconcileFocus: false) }
        reconcileAllFocus()
    }

    private var hasAuxiliaryKeyWindow: Bool {
        guard let keyWindow = NSApp.keyWindow else { return false }
        if keyWindow === keyHandoffPanel { return false }
        return !panels.values.contains { $0.ownsWindow(keyWindow) }
    }

    private func capturePreviousFrontAppIfNeeded() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontApp = front
        }
    }

    private func restorePreviousFrontAppIfNeeded() {
        guard !hasAuxiliaryKeyWindow else {
            previousFrontApp = nil
            return
        }
        if let previousFrontApp, !previousFrontApp.isTerminated {
            NSApp.yieldActivation(to: previousFrontApp)
            _ = previousFrontApp.activate()
        }
        previousFrontApp = nil
    }

    private func handoffKey(from panel: NSPanel, restoreExternalApp: Bool) {
        panel.makeFirstResponder(nil)
        keyHandoffPanel.orderFrontRegardless()
        keyHandoffPanel.makeKey()
        keyHandoffPanel.orderOut(nil)
        if restoreExternalApp {
            restorePreviousFrontAppIfNeeded()
        }
    }

    private func reconcileAllFocus(explicitDisplayID: UInt32? = nil) {
        var wantedByDisplay: [UInt32: Bool] = [:]
        for (id, panel) in panels {
            wantedByDisplay[id] = panel.desiredFocus()
        }
        let plan = coordinator.reconcileFocus(
            wantedByDisplay: wantedByDisplay,
            independentMode: store.data.independentDisplayInteraction,
            explicitDisplayID: explicitDisplayID
        )
        if plan.shouldCapturePreviousFrontApp {
            capturePreviousFrontAppIfNeeded()
        }
        isTransferringFocus = true
        defer { isTransferringFocus = false }
        let handoffOnRelease = plan.acquireDisplayID == nil
        for id in plan.releaseDisplayIDs {
            panels[id]?.releaseKeyboard(handoffKey: handoffOnRelease, restoreExternalApp: false)
        }
        if let acquireID = plan.acquireDisplayID {
            panels[acquireID]?.acquireKeyboard(explicit: explicitDisplayID == acquireID)
        }
        if plan.shouldRestorePreviousFrontApp {
            restorePreviousFrontAppIfNeeded()
        }
    }

    func shouldAutoPeek(displayID: UInt32) -> Bool {
        let screens = NSScreen.screens
        guard let primary = screens.first.flatMap(\.displayID) else { return false }
        let targets = selection.targets(available: screens.compactMap(\.displayID), primary: primary)
        let cursorDisplay = screens.first { $0.frame.contains(NSEvent.mouseLocation) }?.displayID
        return coordinator.shouldAutoPeek(
            displayID: displayID,
            mode: store.data.agentNotificationDisplay,
            targets: targets,
            primary: primary,
            cursorDisplay: cursorDisplay,
            hidden: Set(targets.filter(isHidden)),
            waiting: isPromptWaiting
        )
    }

    private var isPromptWaiting: Bool { !claude.requests.isEmpty || claude.finished != nil }

    private func isHidden(_ displayID: UInt32) -> Bool {
        store.data.hideOnFullscreen && foreground?.hides(display: displayID) ?? false
    }

    
    /// Holds Cmd+Escape only while dragging a Home tile so the drag can be cancelled without capturing bare keys on hover.
    private func syncHoverKeys() {
        let dragging = panels.values.contains(where: \.isDraggingHomeTile)
        if dragging, dragEscapeKey == nil {
            dragEscapeKey = GlobalShortcut(id: 13, key: kVK_Escape, modifiers: Int(cmdKey), name: "Cmd+Escape") { [weak self] in
                _ = self?.panels.values.first(where: \.isDraggingHomeTile)?.handle(key: .escape, option: false)
            }
        } else if !dragging {
            dragEscapeKey?.unregister()
            dragEscapeKey = nil
        }
    }

    /// The shortcut: on the display the pointer is on (else the first).
    /// Where the open Notch under the pointer ends, so Settings opens below it.
    func openBottom() -> CGFloat? {
        let mouse = NSEvent.mouseLocation
        return panels.values.lazy.compactMap { $0.openBottom(on: mouse) }.first
    }

    func toggleFromKeyboard() {
        let target = panels.values.first { $0.holds(NSEvent.mouseLocation) } ?? panels.values.first
        target?.toggleFromKeyboard()
    }

    /// Arrows, Esc, and focused Files shortcuts for whichever Notch has the keyboard.
    private func keyDown(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        guard let panel = panels.values.first(where: \.isKey) else { return false }
        if panel.handleFilesKey(code: code, flags: flags) { return true }
        let allowCommandEscape = code == kVK_Escape && panel.isDraggingHomeTile && !flags.contains(.control)
        guard flags.isDisjoint(with: [.command, .control]) || allowCommandEscape else { return false }
        let key: NotchKey
        switch code {
        case kVK_LeftArrow: key = .left
        case kVK_RightArrow: key = .right
        case kVK_UpArrow: key = .up
        case kVK_DownArrow: key = .down
        case kVK_Escape: key = .escape
        default: return false
        }
        return panel.handle(key: key, option: flags.contains(.option))
    }

    /// Makes the panels match the display rule: adds, removes and resizes them.
    private func sync() {
        let screens = NSScreen.screens
        // The primary display is the one with the menu bar, first in the list.
        guard let primary = screens.first.flatMap(\.displayID) else { return }
        let targetList = selection.targets(available: screens.compactMap(\.displayID), primary: primary)
        let targets = Set(targetList)
        let syncResult = coordinator.sync(targetDisplays: targetList, primaryDisplay: primary)

        for (id, panel) in panels where !targets.contains(id) {
            claude.clearHolds(displayID: id)
            panel.tearDown()
            panels[id] = nil
        }
        if syncResult.droppedActiveExternalSession,
           !panels.values.contains(where: { $0.desiredFocus() }) {
            restorePreviousFrontAppIfNeeded()
        }
        for id in targets {
            if let panel = panels[id] { panel.reposition() } else { let panel = NotchPanel(displayID: id, data: store.data, focus: focus, tasks: tasks, nowPlaying: nowPlaying, agenda: agenda, shelf: shelf, screenshots: screenshots, system: system, usage: usage, claude: claude, update: update)
                panel.shouldAutoPeek = { [weak self] displayID in self?.shouldAutoPeek(displayID: displayID) ?? false }
                panel.canActivateAppForKeyboard = { [weak self] in !(self?.hasAuxiliaryKeyWindow ?? false) }
                panel.onHandoffKey = { [weak self] window, restore in self?.handoffKey(from: window, restoreExternalApp: restore) }
                panel.onRestorePreviousFrontApp = { [weak self] in self?.restorePreviousFrontAppIfNeeded() }
                panel.onClearPreviousFrontApp = { [weak self] in self?.previousFrontApp = nil }
                panel.isExternalResignAllowed = { [weak self] in !(self?.isTransferringFocus ?? false) }
                panel.onFocusNeedsReconcile = { [weak self] explicitID in self?.reconcileAllFocus(explicitDisplayID: explicitID) }
                panel.onKeysChanged = { [weak self] in self?.syncHoverKeys() }
                panel.onHomeOrderChanged = { [weak self] order in self?.store.update { $0.homeOrder = order } }
                panel.onPageOrderChanged = { [weak self] order in self?.store.update { $0.pageOrder = order } }
                panel.onLaunchDismiss = { [weak self] in self?.dismissMoveToApplications() }
                panel.onWelcomeComplete = { [weak self] in self?.completeWelcome() }
                panel.onChooseOnboardingPhoto = { [weak self] in self?.chooseOnboardingPhoto() }
                panel.onOnboardingSkip = { [weak self] in self?.skipOnboarding() }
                panel.onOnboardingFinish = { [weak self] draft in self?.finishOnboarding(draft) }
                panels[id] = panel
            }
        }
        applyForeground()
        reconcileAllFocus()
        if launchMode != .idle, !panels.values.contains(where: { $0.launchMode == launchMode }) {
            if launchMode == .onboarding {
                let draft = store.data.hasCompletedWelcome ? OnboardingDraft.fromStore(store.data) : OnboardingDraft.recommended(detectedProviders: AIProviderDetection.detectInstalled())
                presentOnboarding(draft: draft, preferredDisplay: primary)
            } else {
                (panels[primary] ?? panels.values.first)?.setLaunchMode(launchMode)
            }
        }
        syncHoverKeys() // a removed Notch no longer wants them
    }

    private func dismissMoveToApplications() {
        let next: LaunchMode = (store.data.hasCompletedWelcome || store.data.hasExistingUserData) ? .idle : .welcome
        launchMode = next
        if let primary = NSScreen.screens.first.flatMap(\.displayID) {
            panels[primary]?.setLaunchMode(next)
        }
    }

    private func presentOnboarding(draft: OnboardingDraft, preferredDisplay: UInt32? = NSScreen.screens.first.flatMap(\.displayID)) {
        launchMode = .onboarding
        let detected = AIProviderDetection.detectInstalled()
        let target = preferredDisplay.flatMap { panels[$0] } ?? panels.values.first
        target?.setLaunchMode(.onboarding, draft: draft, detectedProviders: detected)
    }

    private func completeWelcome() {
        let detected = AIProviderDetection.detectInstalled()
        presentOnboarding(draft: OnboardingDraft.recommended(detectedProviders: detected))
    }

    private func skipOnboarding() {
        launchMode = .idle
        panels.values.forEach {
            $0.setLaunchMode(.idle, suppress: true)
            $0.apply(store.data)
        }
        if !store.data.hasCompletedWelcome {
            store.update { $0.hasCompletedWelcome = true }
        }
    }

    private func finishOnboarding(_ draft: OnboardingDraft) {
        launchMode = .idle
        panels.values.forEach { $0.setLaunchMode(.idle, suppress: true) }
        if let pendingPhotoURL = draft.pendingPhotoURL {
            store.setPhoto(pendingPhotoURL)
        }
        store.update { draft.apply(to: &$0) }
        if draft.features.contains(.aiAgents) {
            claude.setPrompts(matching: draft.hookApps)
        }
    }

    private func chooseOnboardingPhoto() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
        panel.allowsMultipleSelection = false
        NSApp.activate()
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func refreshForegroundAfterTransition() {
        refreshForeground()
        // The window list lags app/Space transitions; look again as it settles (one-shots, not a poll).
        for delay in [0.3, 0.7, 1.4, 2.5] { // the fullscreen exit animation can outlast 1.4s (issue #49)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.refreshForeground() }
            }
        }
    }

    private func refreshForeground() {
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displays = NSScreen.screens.compactMap { screen in
            screen.displayID.map { DisplayBounds(id: $0, bounds: CGDisplayBounds($0), topInset: screen.safeAreaInsets.top) }
        }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let windows = list.compactMap { w -> WindowInfo? in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, let layer = w[kCGWindowLayer as String] as? Int,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dict) else { return nil }
            return WindowInfo(pid: pid, layer: layer, bounds: rect)
        }
        // CatNotch itself in front (hovered or clicked): keep the previous frontmost app's metadata,
        // but recompute per-display fullscreen from the live window list so leaving fullscreen unhides
        // that display (issue #49) while another display's fullscreen stays hidden (issue #71).
        if front.processIdentifier == ownPID {
            let fullscreenDisplays = ForegroundState.detectFullscreenDisplays(windows: windows, displays: displays, ignoringPID: ownPID)
            if foreground?.fullscreenDisplays != fullscreenDisplays {
                foreground = ForegroundState(
                    fullscreenDisplays: fullscreenDisplays,
                    display: foreground?.display ?? CGMainDisplayID(),
                    bundle: foreground?.bundle ?? ""
                )
                applyForeground()
            }
            return
        }

        foreground = ForegroundState.detect(
            pid: front.processIdentifier,
            bundle: front.bundleIdentifier ?? "",
            windows: windows,
            displays: displays,
            mainDisplay: CGMainDisplayID(),
            ignoringPID: ownPID
        )
        applyForeground()
    }

    private func applyForeground() {
        for (id, panel) in panels { panel.setHidden(isHidden(id)) }
        // The displays that can show a waiting prompt may have changed: every panel asks again.
        if isPromptWaiting {
            panels.values.forEach { $0.update(reconcileFocus: false) }
            reconcileAllFocus()
        }
    }
}
