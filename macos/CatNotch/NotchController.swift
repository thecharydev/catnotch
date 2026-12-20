import AppKit
import Carbon.HIToolbox
import CatNotchCore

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
    private var foreground: ForegroundState?
    private var dragEscapeKey: GlobalShortcut?
    private var launchMode: LaunchMode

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
            self?.panels.values.forEach { $0.update() }
        }
        // Settings changes the rule through the store; every Notch follows live. Lives as long as the app.
        _ = store.observe { [weak self] data in MainActor.assumeIsolated { // other settings share the store: only a real change re-syncs
            guard let self else { return }
            if data.displaySelection != self.selection { self.selection = data.displaySelection }
            self.panels.values.forEach { $0.apply(data) } // the look changed in Settings
            self.applyForeground() // Hide in fullscreen may have changed
        } }
        // Monitors live as long as the app. Global sees moves over other apps (panels ignore the mouse), local over ours.
        // A file dragged toward the Notch opens it on Files, so it can take the drop (drags send no mouse moved events).
        let press: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pressed() } }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: press)
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in press(event); return event }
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
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshForeground()
                    // The window list lags the Space switch animation; look again as it settles (a few one shots, not a poll).
                    for delay in [0.3, 0.7, 1.4, 2.5] { // the fullscreen exit animation can outlast 1.4s (issue #49)
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { self?.refreshForeground() } }
                    }
                }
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

    private func pointerMoved(dragging: Bool = false) {
        let files = dragging && dragBoard.changeCount != boardAtPress
            && dragBoard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        panels.values.forEach { $0.update(fileDrag: files) }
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

    /// Arrows and Esc for whichever Notch has the keyboard. Anything with Command or Control is not ours.
    private func keyDown(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        guard let panel = panels.values.first(where: \.isKey) else { return false }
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
        let targets = Set(selection.targets(available: screens.compactMap(\.displayID), primary: primary))

        for (id, panel) in panels where !targets.contains(id) {
            panel.setHidden(true)
            panels[id] = nil
        }
        for id in targets {
            if let panel = panels[id] { panel.reposition() } else { let panel = NotchPanel(displayID: id, data: store.data, focus: focus, tasks: tasks, nowPlaying: nowPlaying, agenda: agenda, shelf: shelf, screenshots: screenshots, system: system, usage: usage, claude: claude, update: update)
                panel.onKeysChanged = { [weak self] in self?.syncHoverKeys() }
                panel.onHomeOrderChanged = { [weak self] order in self?.store.update { $0.homeOrder = order } }
                panel.onLaunchDismiss = { [weak self] in self?.dismissMoveToApplications() }
                panel.onWelcomeComplete = { [weak self] in self?.completeWelcome() }
                panel.onChooseOnboardingPhoto = { [weak self] in self?.chooseOnboardingPhoto() }
                panel.onOnboardingSkip = { [weak self] in self?.skipOnboarding() }
                panel.onOnboardingFinish = { [weak self] draft in self?.finishOnboarding(draft) }
                panels[id] = panel
            }
        }
        applyForeground()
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
            for app in AIApp.allCases {
                let wanted = draft.hookApps.contains(app)
                if claude.isOn(app) != wanted {
                    claude.setPrompts(app, wanted)
                }
            }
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

    private func refreshForeground() {
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        // CatNotch itself in front (hovered or clicked): leave everything as it was. Except a hidden Notch (issue #49):
        // it can only be in front after a Space switch landed on us, and a stale fullscreen would keep the Notch hidden there.
        if front.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            if foreground?.fullscreen == true { foreground?.fullscreen = false; applyForeground() }
            return
        }

        let displays = NSScreen.screens.compactMap { screen in
            screen.displayID.map { DisplayBounds(id: $0, bounds: CGDisplayBounds($0), topInset: screen.safeAreaInsets.top) }
        }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        let windows = list.compactMap { w -> WindowInfo? in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, let layer = w[kCGWindowLayer as String] as? Int,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: dict) else { return nil }
            return WindowInfo(pid: pid, layer: layer, bounds: rect)
        }
        foreground = ForegroundState.detect(pid: front.processIdentifier, bundle: front.bundleIdentifier ?? "", windows: windows, displays: displays, mainDisplay: CGMainDisplayID())
        applyForeground()
    }

    private func applyForeground() {
        let hide = store.data.hideOnFullscreen
        for (id, panel) in panels { panel.setHidden(hide && foreground?.hides(display: id) ?? false) }
    }
}
