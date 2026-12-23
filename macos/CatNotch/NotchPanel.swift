import AppKit
import os
import Quartz
import SwiftUI
import CatNotchCore

private let focusLogger = Logger(subsystem: "com.thecharydev.catnotch", category: "focus")

// The open size: the Home row of tiles, and the focus tile and task list side by side (see NotchView). Grows as features fill the pages.
private let openSize = CGSize(width: 700, height: 300)
// The dock under the open Notch: a 32pt pill and the 4pt gap above it, as in the Electron version.
private let dockHeight: CGFloat = 36
// The apps tray beside the open Notch: a 42pt column and the 6pt gap before it.
private let trayRoom: CGFloat = 48 + NotchLayout.openEar // and past the open Notch's flared top corners

/// Hosting view with a tracking area, so the pointer leaving the panel is seen while it takes mouse events.
private final class TrackedHostingView<Content: View>: NSHostingView<Content> {
    var onPointer: () -> Void = {}
    var shouldTakeKeyOnClick: () -> Bool = { true }
    var onClickFocus: () -> Void = {}
    private var area: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) } // only ours: the hosting view keeps its own for SwiftUI hover
        let new = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(new)
        area = new
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } // the panel can be key now; a first click must still land
    override func mouseDown(with event: NSEvent) {
        if shouldTakeKeyOnClick() {
            onClickFocus()
        }
        super.mouseDown(with: event)
    }
    // Always call super: SwiftUI's own tracking areas deliver through these, so without it `onHover` never fires (no remove cross, no row highlight).
    override func mouseMoved(with event: NSEvent) { super.mouseMoved(with: event); HandCursor.cursor.set(); onPointer() }
    override func mouseEntered(with event: NSEvent) { super.mouseEntered(with: event); HandCursor.cursor.set(); onPointer() }
    override func cursorUpdate(with event: NSEvent) { HandCursor.cursor.set() } // AppKit's own reset to the arrow
    override func mouseExited(with event: NSEvent) { super.mouseExited(with: event); onPointer() }
}

/// A panel AppKit may not nudge below the menu bar: the drawn Notch must sit where the hit rect says.
private final class TopPanel: NSPanel {
    override var canBecomeKey: Bool { true } // the quick-add field needs the keyboard; a nonactivating panel takes it without activating the app
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QuickLookCoordinator.shared.beginControl(for: panel) }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { QuickLookCoordinator.shared.endControl(for: panel) }
    }
}

/// One transparent panel at the top centre of one display. It ignores the mouse (clicks fall through) except while open.
/// Pointer input is event driven: NotchController owns the monitors and calls `update()`; the tracking area does too.
@MainActor
final class NotchPanel {
    let displayID: UInt32
    private let model = NotchModel(open: openSize)
    private let panel: TopPanel
    private let claude: ClaudeModel
    private let agenda: AgendaModel
    private let shelf: ShelfModel
    private let screenshots: ScreenshotModel
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private var externalBarLayout: ExternalBarLayout = .balancedGlance
    private var externalBarWidth: CGFloat = NotchSize.defaultExternalWidth
    private var lastSolid = false
    private var lastFileDrag = false
    private var held = CGSize.zero // the open size the panel is framed for
    private var windowHeight: CGFloat = 0 // the window's height; see `place`
    private let headroom: CGFloat = 24 // how much taller than needed the window may stay before it shrinks back
    private var shrink: Task<Void, Never>?
    private var focusState = NotchFocusState()
    private var isTrackingMenu = false
    private var isReleasingKeyboard = false
    private var peeking = false // a request opened the closed Notch
    private var pinned = false // the shortcut opened it: stays open with the pointer away (spec 0031)
    private var suppressed = false // Esc closed it: stays closed until the pointer has left
    private var leave = LeaveIntent() // whether the pointer is leaving the open Notch (Electron's away timer)
    private var leaveTimer: Task<Void, Never>?
    private var settleTimer: Task<Void, Never>?
    private var leaveExpired = false // the pointer stopped past the reach for long enough
    private var lastOpenSize = CGSize.zero
    private var resizedAt = Date.distantPast
    var shouldAutoPeek: ((UInt32) -> Bool)?
    var canActivateAppForKeyboard: () -> Bool = { true }
    var onHandoffKey: ((NSPanel, Bool) -> Void)?
    var onRestorePreviousFrontApp: (() -> Void)?
    var onClearPreviousFrontApp: (() -> Void)?
    var isExternalResignAllowed: () -> Bool = { true }
    var onFocusNeedsReconcile: ((UInt32?) -> Void)?
    /// Told when drag-escape hot key state may have changed.
    var onKeysChanged: () -> Void = {}
    var onHomeOrderChanged: (([HomeTile]) -> Void)?
    var onPageOrderChanged: (([NotchPage]) -> Void)?
    var onLaunchDismiss: (() -> Void)?
    var onWelcomeComplete: (() -> Void)?
    var onChooseOnboardingPhoto: (() -> URL?)?
    var onOnboardingSkip: (() -> Void)?
    var onOnboardingFinish: ((OnboardingDraft) -> Void)?

    init(displayID: UInt32, data: StoreData, focus: FocusModel, tasks: TaskModel, nowPlaying: NowPlayingModel, agenda: AgendaModel, shelf: ShelfModel, screenshots: ScreenshotModel, system: SystemModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel) {
        self.displayID = displayID
        self.claude = claude
        self.agenda = agenda
        self.shelf = shelf
        self.screenshots = screenshots
        panel = TopPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true

        let view = TrackedHostingView(rootView: NotchView(model: model, focus: focus, tasks: tasks, nowPlaying: nowPlaying, agenda: agenda, shelf: shelf, screenshots: screenshots, system: system, usage: usage, claude: claude, update: update))
        view.onPointer = { [weak self] in self?.update() }
        view.shouldTakeKeyOnClick = { [weak self] in self?.model.peek == false }
        view.onClickFocus = { [weak self] in
            guard let self else { return }
            self.focusState.requestExplicitFocus()
            self.onFocusNeedsReconcile?(self.displayID)
        }
        model.resized = { [weak self] in self?.resized() }
        model.onLock = { [weak self] in self?.update() }
        model.onHomeOrderChanged = { [weak self] order in self?.onHomeOrderChanged?(order) }
        model.onPageOrderChanged = { [weak self] order in self?.onPageOrderChanged?(order) }
        model.onLaunchDismiss = { [weak self] in self?.onLaunchDismiss?() }
        model.onChooseOnboardingPhoto = { [weak self] in self?.onChooseOnboardingPhoto?() }
        model.onOnboardingSkip = { [weak self] in self?.onOnboardingSkip?() }
        model.onOnboardingFinish = { [weak self] draft in self?.onOnboardingFinish?(draft) }
        model.onInstallCollapse = { [weak self] in
            guard let self else { return }
            self.suppressed = true
            self.pinned = false
            self.model.launchMode = .idle
            self.model.isOpen = false
            self.update()
        }
        model.onWelcomeBeginHome = { [weak self] in
            guard let self else { return }
            self.pinned = true
            self.update()
        }
        model.onWelcomeComplete = { [weak self] in
            guard let self else { return }
            self.onWelcomeComplete?()
            self.update()
        }
        panel.contentView = view
        apply(data)
        reposition()
        // Another app took the keyboard (a click elsewhere): a pinned Notch lets go, and inactive Notch drops section focus.
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.isReleasingKeyboard && !self.hasChildPresentation && self.isExternalResignAllowed() {
                    self.focusState.externalResign()
                    self.onClearPreviousFrontApp?()
                    if self.pinned { self.pinned = false }
                    self.update()
                }
                if !QuickLookCoordinator.shared.isOpen {
                    self.model.activeFilesSection = nil
                }
                self.onKeysChanged()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onKeysChanged() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.isOpen, (self.panel.isKeyWindow || NSApp.keyWindow === self.panel) else { return }
                self.isTrackingMenu = true
                self.update()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isTrackingMenu else { return }
                self.isTrackingMenu = false
                DispatchQueue.main.async { MainActor.assumeIsolated { self.update() } }
            }
        })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Releases timers, observers, focus, and window resources when this display is removed.
    func tearDown() {
        shrink?.cancel()
        shrink = nil
        leaveTimer?.cancel()
        leaveTimer = nil
        settleTimer?.cancel()
        settleTimer = nil
        setHidden(true)
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        panel.orderOut(nil)
        panel.close()
    }

    func ownsWindow(_ window: NSWindow) -> Bool {
        window === panel
    }

    func clearStaleFileDrag() {
        if model.fileDrag {
            model.fileDrag = false
            update()
        }
    }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    /// The bottom of the open Notch and its dock, if `point` is on this display (Settings opens under it).
    func openBottom(on point: NSPoint) -> CGFloat? {
        guard let screen, screen.frame.contains(point) else { return nil }
        return model.hover.panelFrame(in: screen.frame).minY
    }

    /// Sizes the closed Notch from the hardware notch (or the default) and pins the panel to the display.
    func reposition() {
        guard let screen else { return }
        let menuBarHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        let bar = NotchSize.closedWithWings(
            screenWidth: screen.frame.width, safeTop: screen.safeAreaInsets.top,
            leftWidth: screen.auxiliaryTopLeftArea?.width, rightWidth: screen.auxiliaryTopRightArea?.width,
            externalLayout: externalBarLayout, externalWidth: externalBarWidth, menuBarHeight: menuBarHeight)
        model.hover.closed = bar.size
        model.cutout = bar.cutout
        model.externalBarLayout = externalBarLayout
        model.externalBarWidth = externalBarWidth
        model.menuBarHeight = menuBarHeight
        model.displayID = displayID
        if bar.cutout > 0 { model.hover.closed.width = bar.cutout + 2 * model.wing } // as wide as what it shows
        model.hover.chrome = dockHeight
        model.hover.side = trayRoom
        place(held == .zero ? model.hover.open : held)
        update()
    }

    /// The panel frame for an open size of `open`. The window is never shorter than the tallest page (Claude with five
    /// sessions) needs, so switching pages never resizes it in the middle of SwiftUI's own update: that laid the new page
    /// out in the old window for a frame and left the Notch off the top of the screen (Calendar, then Claude). It only
    /// grows past that for something taller (a request strip), and follows it back down once it is gone.
    private func place(_ open: CGSize) {
        guard let screen else { return }
        var hover = model.hover
        hover.open = open
        var frame = hover.panelFrame(in: screen.frame)
        let tallest = NotchLayout.open(content: NotchLayout.claudeSessionsContent(count: NotchLayout.claudeRowsMax), closedHeight: hover.closed.height).height + hover.chrome
        let target = max(frame.height, tallest)
        if target > windowHeight || windowHeight > target + headroom { windowHeight = target }
        frame.origin.y -= windowHeight - frame.height // the top stays on the screen's edge
        frame.size.height = windowHeight
        panel.setFrame(frame, display: true)
    }

    /// The page changed the open size. The panel grows at once so the Notch can spring into it, and shrinks once it
    /// has settled, so its transparent margin does not catch clicks meant for the apps below.
    private func resized() {
        let open = model.hover.open
        let sizeChanged = open != lastOpenSize
        if held.height > open.height || held.width > open.width { model.hover.shrunkFrom = held } // the pointer may be on the old dock
        held = CGSize(width: max(held.width, open.width), height: max(held.height, open.height))
        if model.isOpen && sizeChanged && lastOpenSize != .zero {
            resizedAt = Date()
        }
        lastOpenSize = open
        place(held)
        shrink?.cancel()
        shrink = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled, let self else { return }
            held = model.hover.open
            place(held)
            update()
        }
    }

    /// Takes the saved look.
    func apply(_ data: StoreData) {
        model.style = data.notchStyle
        model.flavor = data.notchFlavor
        model.tint = data.notchTint
        model.coatName = data.catAccent
        // Other settings share the store: set only what changed, so Home is not redrawn for a task.
        if model.character != data.avatar { model.character = data.avatar }
        if model.accentCharacter != data.accentCharacter { model.accentCharacter = data.accentCharacter }
        if model.photo != data.photo { model.photo = data.photo }
        if model.companionLook != data.companionLook { model.companionLook = data.companionLook }
        if model.companionSleeps != data.companionSleepOn { model.companionSleeps = data.companionSleepOn }
        if model.companionReacts != data.companionReact { model.companionReacts = data.companionReact }
        if model.ambientVideo != data.ambientVideo { model.ambientVideo = data.ambientVideo }
        if model.closedClock != data.closedClock { model.closedClock = data.closedClock }
        if model.closedCompanion != data.closedCompanion { model.closedCompanion = data.closedCompanion }
        if model.showAvatar != data.showAvatar { model.showAvatar = data.showAvatar }
        if model.showMusic != data.showMusic { model.showMusic = data.showMusic }
        if model.homeOrder != data.homeOrder { model.homeOrder = data.homeOrder }
        if model.pageOrder != data.pageOrder { model.pageOrder = data.pageOrder }
        if model.pagesOff != data.pagesOff {
            model.pagesOff = data.pagesOff
            if data.pagesOff.contains(model.page) { withAnimation(NotchMotion.page(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { model.page = .home } } // the page it was on is gone
        }
        if !data.showCalendar && model.page == .calendar {
            withAnimation(NotchMotion.page(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { model.page = .home }
        }
        let newWidth = CGFloat(data.externalBarWidth)
        let layoutChanged = externalBarLayout != data.externalBarLayout || externalBarWidth != newWidth
        externalBarLayout = data.externalBarLayout
        externalBarWidth = newWidth
        model.externalBarLayout = data.externalBarLayout
        model.externalBarWidth = newWidth
        if layoutChanged {
            reposition()
        }
    }

    private var hasChildPresentation: Bool {
        isTrackingMenu
            || QuickLookCoordinator.shared.isOpen
            || panel.attachedSheet != nil
            || (panel.childWindows?.contains(where: \.isVisible) ?? false)
    }

    private var hasInteractionHold: Bool {
        model.draggingHomeTile != nil ||
        model.draggingNotchPage != nil ||
        (FileDrag.shared.isDragging && (FileDrag.shared.sourceDisplayID == nil || FileDrag.shared.sourceDisplayID == displayID))
    }

    func fastShouldHandlePointer(dragging: Bool, cursor: CGPoint) -> Bool {
        if dragging || model.isOpen || pinned || peeking || model.launchMode != .idle || hasChildPresentation || hasInteractionHold {
            return true
        }
        guard let screen else { return false }
        let triggerBand = screen.frame.maxY - max(model.hover.closed.height, 48) - NotchHover.dragReach
        return cursor.y >= triggerBand && cursor.x >= screen.frame.minX && cursor.x <= screen.frame.maxX
    }

    /// `fileDrag`: a file is being dragged and the pointer is moving it. The Notch opens from further off, on Files,
    /// so the file can be dropped straight onto the shelf.
    func update(fileDrag: Bool = false, reconcileFocus: Bool = true) {
        guard let screen, panel.alphaValue > 0 else { return } // hidden: no hover, no clicks
        defer { onKeysChanged() }
        let cursor = NSEvent.mouseLocation
        var inside = model.hover.isOpen(cursor: cursor, in: screen.frame, wasOpen: model.isOpen, dragging: fileDrag)
        let near = inside
        if model.isOpen {
            model.hover.settle(cursor: cursor, in: screen.frame)
            // Active launch experience, Home tile drag, Quick Look, child menu/popover, or outgoing file drag keeps the Notch open until finished or dismissed.
            if hasInteractionHold || hasChildPresentation || model.launchMode != .idle {
                leaveTimer?.cancel()
                inside = true
            } else {
                // Past the reach it lets go by intent, as Electron does: heading away closes it, a pointer that stops there closes it
                // after a beat, and heading back (or a page resizing under a still pointer) keeps it.
                let distance = model.hover.distance(from: cursor, in: screen.frame)
                let sinceResize = Date().timeIntervalSince(resizedAt)
                let settling = sinceResize < LeaveIntent.settle
                if !settling { settleTimer?.cancel() }
                switch leave.step(distance: distance, settling: settling) {
                case .stay:
                    leaveTimer?.cancel()
                    inside = true
                    // If the pointer stopped outside while settling, re-check once settling finishes instead of staying open.
                    if settling && distance > NotchHover.leaveReach {
                        settleTimer?.cancel()
                        let remaining = max(0.02, LeaveIntent.settle - sinceResize)
                        settleTimer = Task { [weak self] in
                            try? await Task.sleep(for: .seconds(remaining))
                            guard !Task.isCancelled, let self else { return }
                            update()
                        }
                    }
                case .close: leaveTimer?.cancel(); settleTimer?.cancel()
                case .keep: inside = true
                case .wait:
                    inside = true
                    leaveTimer?.cancel()
                    leaveTimer = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(LeaveIntent.still))
                        guard !Task.isCancelled, let self else { return }
                        leaveExpired = true
                        update()
                    }
                }
                if leaveExpired && !near { inside = false }
            }
        } else {
            leave.reset()
            leaveTimer?.cancel()
            settleTimer?.cancel()
            lastOpenSize = .zero
        }
        leaveExpired = false
        let waiting = !claude.requests.isEmpty || claude.finished != nil
        let canAutoPeek = shouldAutoPeek?(displayID) ?? true
        // The request that opened it alone was answered (or gone): fold, not open the page under the pointer that clicked it.
        if !waiting && peeking && !pinned { suppressed = true }
        if suppressed { if inside { inside = false } else { suppressed = false } } // Esc: not again until the pointer has left
        // A waiting request keeps the Notch open, to the request alone while the pointer is elsewhere.
        // The request alone stays alone for as long as it waits, even with the pointer on it (as the Electron strip does),
        // so hovering a question opens its card, not the whole page under it. It is alone only if it came to a closed Notch.
        if !waiting || pinned || !canAutoPeek { peeking = false } else if !model.isOpen && !inside { peeking = true }
        model.peek = peeking
        model.pointerInside = inside && near // the pointer itself, not the beat the Notch waits before letting go
        let open = inside || (waiting && canAutoPeek) || pinned || model.locked || model.launchMode != .idle || hasChildPresentation || hasInteractionHold
        model.fileDrag = fileDrag && inside && model.launchMode == .idle
        if inside && fileDrag && model.launchMode == .idle && model.page != .files { withAnimation(NotchMotion.page(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { model.page = .files } }
        // Open, the panel takes the mouse only over the Notch: the margin that keeps it open must let clicks through.
        // The request alone draws no dock and no apps tray, so their room must not catch clicks either.
        var hitArea = model.hover
        if model.peek || model.launchMode != .idle { hitArea.chrome = 0; hitArea.side = 0 }
        let solid = open && hitArea.hits(cursor: cursor, in: screen.frame)
        if panel.ignoresMouseEvents == solid { panel.ignoresMouseEvents = !solid }
        if open != model.isOpen {
            model.isOpen = open
            if open {
                if !model.peek && model.launchMode == .idle,
                   model.page == .files && model.activeFilesSection == nil {
                    model.activeFilesSection = (!shelf.entries.isEmpty || screenshots.items.isEmpty) ? .shelf : .screenshots
                }
            } else {
                shrink?.cancel()
                shrink = nil
                leaveTimer?.cancel()
                leaveTimer = nil
                settleTimer?.cancel()
                settleTimer = nil
                model.hover.shrunkFrom = nil
                model.activeFilesSection = nil
                model.shelfSelection.removeAll()
                model.screenshotsSelection.removeAll()
            }
        }
        lastSolid = solid
        lastFileDrag = fileDrag
        if reconcileFocus {
            if let onFocusNeedsReconcile {
                onFocusNeedsReconcile(nil)
            } else {
                reconcileKeyboardFocus(open: open, solid: solid, fileDrag: fileDrag)
            }
        }
    }

    /// Evaluates whether this panel currently wants exclusive keyboard focus.
    func desiredFocus() -> Bool {
        guard panel.alphaValue > 0, model.isOpen else {
            focusState.reset()
            return false
        }
        if hasChildPresentation {
            return focusState.hasFocus || panel.isKeyWindow
        }
        _ = focusState.evaluate(NotchFocusInput(
            isVisible: true,
            isOpen: true,
            pointerHitsInteractiveArea: lastSolid,
            isPinned: pinned,
            isLaunchExperience: model.launchMode != .idle,
            hasInteractionHold: hasInteractionHold,
            hasChildPresentation: false,
            isIncomingFileDrag: lastFileDrag,
            isPanelKey: panel.isKeyWindow
        ))
        return focusState.hasFocus
    }

    private func reconcileKeyboardFocus(open: Bool, solid: Bool, fileDrag: Bool) {
        let action = focusState.evaluate(NotchFocusInput(
            isVisible: panel.alphaValue > 0,
            isOpen: open,
            pointerHitsInteractiveArea: solid,
            isPinned: pinned,
            isLaunchExperience: model.launchMode != .idle,
            hasInteractionHold: hasInteractionHold,
            hasChildPresentation: hasChildPresentation,
            isIncomingFileDrag: fileDrag,
            isPanelKey: panel.isKeyWindow
        ))
        switch action {
        case .acquire:
            acquireKeyboard(explicit: false)
        case .release:
            releaseKeyboard(handoffKey: true, restoreExternalApp: true)
        case .none:
            break
        }
    }

    /// Called when another application becomes active so CatNotch never steals focus back.
    func externalAppActivated(pid: pid_t) {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return }
        onClearPreviousFrontApp?()
        if focusState.hasFocus || panel.isKeyWindow || pinned {
            focusState.externalResign()
            pinned = false
            update()
        }
    }

    // MARK: keyboard (spec 0031)

    var isKey: Bool { panel.isKeyWindow }
    var isDraggingHomeTile: Bool { model.draggingHomeTile != nil }
    var launchMode: LaunchMode { model.launchMode }
    func holds(_ point: CGPoint) -> Bool { screen?.frame.contains(point) ?? false }
    /// A field is being typed in: the keys are the field's, except Esc.
    private var typing: Bool { panel.firstResponder is NSText }

    /// The shortcut: open and take the keyboard, or close.
    func toggleFromKeyboard() {
        guard panel.isVisible else { return }
        if model.isOpen && !model.peek { dismiss(); return } // a request peek is not the page: the shortcut opens that
        suppressed = false
        pinned = true
        focusState.requestExplicitFocus()
        update(reconcileFocus: false)
        onFocusNeedsReconcile?(displayID)
    }

    /// Activates or clears a one-time launch experience (`moveToApplications`, `welcome`, or `onboarding`).
    func setLaunchMode(_ mode: LaunchMode, draft: OnboardingDraft? = nil, detectedProviders: Set<LimitsProvider> = [], suppress: Bool = false) {
        model.welcomeTransitioningToHome = false
        model.welcomeCatTarget = nil
        if let draft {
            model.onboardingSessionID = UUID()
            model.onboardingDraft = draft
            model.onboardingStep = .features
            model.onboardingDetectedProviders = detectedProviders
        }
        model.launchMode = mode
        if mode != .idle {
            suppressed = false
            pinned = true
            focusState.requestExplicitFocus()
            panel.orderFrontRegardless()
            update(reconcileFocus: false)
            onFocusNeedsReconcile?(displayID)
        } else {
            pinned = false
            if suppress { suppressed = true }
            update()
        }
    }

    /// Esc: closes now, and stays closed until the pointer has left.
    private func dismiss() {
        pinned = false
        model.locked = false
        suppressed = true
        update()
    }

    func acquireKeyboard(explicit: Bool = false) {
        focusLogger.info("acquireKeyboard display=\(self.displayID, privacy: .public) explicit=\(explicit, privacy: .public) appActive=\(NSApp.isActive, privacy: .public)")
        if !NSApp.isActive, explicit || canActivateAppForKeyboard() {
            NSApp.activate()
        }
        panel.makeKey()
        if model.page == .files && model.activeFilesSection == nil && !model.peek && model.launchMode == .idle {
            model.activeFilesSection = (!shelf.entries.isEmpty || screenshots.items.isEmpty) ? .shelf : .screenshots
        }
    }

    /// A closed or unhovered Notch must not keep the keyboard, or the app the user was in would stop hearing keys.
    /// Hands key back via `NotchController`'s `keyHandoffPanel` when no sibling Notch panel is taking focus.
    func releaseKeyboard(handoffKey: Bool = true, restoreExternalApp: Bool = true) {
        isReleasingKeyboard = true
        defer { isReleasingKeyboard = false }
        focusLogger.info("releaseKeyboard display=\(self.displayID, privacy: .public) handoff=\(handoffKey, privacy: .public) restore=\(restoreExternalApp, privacy: .public) appActive=\(NSApp.isActive, privacy: .public) isKey=\(self.panel.isKeyWindow, privacy: .public)")
        if panel.isKeyWindow {
            panel.makeFirstResponder(nil) // a field left in focus would swallow the arrows next time
            if handoffKey {
                onHandoffKey?(panel, restoreExternalApp)
            }
        } else if restoreExternalApp {
            onRestorePreviousFrontApp?()
        }
    }

    /// Routes Files/Screenshots keyboard shortcuts when that page and section have intentional keyboard focus.
    func handleFilesKey(code: Int, flags: NSEvent.ModifierFlags) -> Bool {
        guard model.isOpen, model.launchMode == .idle, !model.peek, !typing, model.page == .files else { return false }

        var mods: KeyModifiers = []
        if flags.contains(.command) { mods.insert(.command) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.control) { mods.insert(.control) }

        guard let command = FilesKeyCommand.match(keyCode: code, modifiers: mods) else { return false }

        if command == .escape && QuickLookCoordinator.shared.isOpen {
            QuickLookCoordinator.shared.close()
            return true
        }

        let active: NotchModel.FilesSection
        if let current = model.activeFilesSection {
            active = current
        } else {
            switch command {
            case .navigate, .escape:
                return false
            default:
                active = (!shelf.entries.isEmpty || screenshots.items.isEmpty) ? .shelf : .screenshots
                model.activeFilesSection = active
            }
        }

        switch active {
        case .shelf:
            return handleShelfKey(command)
        case .screenshots:
            return handleScreenshotsKey(command)
        }
    }

    private func handleShelfKey(_ command: FilesKeyCommand) -> Bool {
        let ids = shelf.entries.map(\.id)
        switch command {
        case .selectAll:
            shelf.selection.selectAll(ids)
            return true
        case .copy:
            let urls = shelf.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.copyFiles(urls)
            return true
        case .copyPath:
            let urls = shelf.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.copyFilePaths(urls)
            return true
        case .paste:
            return shelf.pasteFromClipboard()
        case .open:
            let urls = shelf.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.open(urls)
            return true
        case .revealInFinder:
            let urls = shelf.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.revealInFinder(urls)
            return true
        case .quickLook:
            let selected = shelf.selectedURLs
            let all = shelf.entries.compactMap(\.url)
            guard !all.isEmpty else { return false }
            if selected.count > 1 {
                QuickLookCoordinator.shared.toggle(urls: selected, initialIndex: 0, from: panel) { [weak self] in
                    self?.update()
                }
            } else {
                let target = selected.first ?? all.first!
                let idx = all.firstIndex(of: target) ?? 0
                QuickLookCoordinator.shared.toggle(urls: all, initialIndex: idx, from: panel) { [weak self] in
                    self?.update()
                }
            }
            return true
        case .removeFromShelf:
            let selected = shelf.selectedEntries
            guard !selected.isEmpty else { return false }
            shelf.remove(selected)
            return true
        case .moveToTrash:
            let selected = shelf.selectedEntries
            guard !selected.isEmpty else { return false }
            shelf.trash(selected)
            return true
        case .escape:
            if !shelf.selection.selected.isEmpty {
                shelf.selection.clear()
                return true
            }
            return false
        case .navigate(let dir, let extend):
            return shelf.selection.navigate(
                direction: dir,
                extend: extend,
                orderedIDs: ids,
                columns: model.filesGridColumns,
                isHorizontalRow: !shelf.showAll
            )
        }
    }

    private func handleScreenshotsKey(_ command: FilesKeyCommand) -> Bool {
        let items = screenshots.items
        switch command {
        case .selectAll:
            screenshots.selection.selectAll(items)
            return true
        case .copy:
            let urls = screenshots.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.copyFiles(urls)
            return true
        case .copyPath:
            let urls = screenshots.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.copyFilePaths(urls)
            return true
        case .paste:
            return shelf.pasteFromClipboard()
        case .open:
            let urls = screenshots.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.open(urls)
            return true
        case .revealInFinder:
            let urls = screenshots.selectedURLs
            guard !urls.isEmpty else { return false }
            FileActions.revealInFinder(urls)
            return true
        case .quickLook:
            let selected = screenshots.selectedURLs
            guard !items.isEmpty else { return false }
            if selected.count > 1 {
                QuickLookCoordinator.shared.toggle(urls: selected, initialIndex: 0, from: panel) { [weak self] in
                    self?.update()
                }
            } else {
                let target = selected.first ?? items.first!
                let idx = items.firstIndex(of: target) ?? 0
                QuickLookCoordinator.shared.toggle(urls: items, initialIndex: idx, from: panel) { [weak self] in
                    self?.update()
                }
            }
            return true
        case .removeFromShelf:
            let selected = screenshots.selectedURLs
            guard !selected.isEmpty else { return false }
            screenshots.remove(selected)
            return true
        case .moveToTrash:
            let selected = screenshots.selectedURLs
            guard !selected.isEmpty else { return false }
            screenshots.trash(selected)
            return true
        case .escape:
            if !screenshots.selection.selected.isEmpty {
                screenshots.selection.clear()
                return true
            }
            return false
        case .navigate(let dir, let extend):
            return screenshots.selection.navigate(
                direction: dir,
                extend: extend,
                orderedIDs: items,
                columns: model.filesGridColumns,
                isHorizontalRow: !screenshots.showAll
            )
        }
    }

    /// Routes a key to what it means on the current page. False means it is not ours and goes on to its owner.
    func handle(key: NotchKey, option: Bool) -> Bool {
        guard model.isOpen else { return false }
        if model.launchMode != .idle {
            guard key == .escape else { return false }
            switch model.launchMode {
            case .moveToApplications:
                onLaunchDismiss?()
            case .welcome:
                model.onWelcomeComplete?()
            case .onboarding:
                model.onOnboardingSkip?()
            case .idle:
                break
            }
            return true
        }
        if key == .escape {
            switch NotchKeys.escapeAction(draggingTile: model.draggingHomeTile != nil, typing: typing, peeking: model.peek) {
            case .cancelTileDrag:
                model.cancelHomeTileDrag?()
            case .blurTextField:
                panel.makeFirstResponder(nil)
            case .dismissPeek:
                if claude.finished != nil {
                    claude.dismissFinished()
                } else if model.claudeOpen {
                    model.claudeShut = true
                    model.claudeOpen = false
                } else if let first = claude.requests.first {
                    claude.answer(first.id, .pass)
                } else {
                    dismiss()
                }
            case .closeNotch:
                dismiss()
            }
            return true
        }
        guard !model.peek, !typing else { return false }
        switch NotchKeys.action(for: key, option: option, page: model.page, daySelected: model.calendarDay != nil) {
        case nil: return false
        case .close?: dismiss()
        case .section(let step)?:
            let next = NotchKeys.page(from: model.page, step: step, among: NotchPage.shown(calendar: agenda.showCalendar, off: model.pagesOff, order: model.pageOrder))
            withAnimation(NotchMotion.page(reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)) { model.page = next }
        case .day(let key)?: model.calendarDay = NotchKeys.day(from: model.calendarDay, key: key, now: Date())
        }
        return true
    }

    /// Hidden over a fullscreen app. Shown again it starts closed.
    /// Hidden is alpha 0, not `orderOut`: an ordered out panel came back on the current Space only, so the other desktops lost the Notch (issue #49).
    func setHidden(_ hidden: Bool) {
        if hidden {
            pinned = false
            model.isOpen = false
            panel.ignoresMouseEvents = true
            panel.alphaValue = 0
            focusState.reset()
            releaseKeyboard(handoffKey: true, restoreExternalApp: false)
            onFocusNeedsReconcile?(nil)
        } else {
            if panel.alphaValue == 0 {
                model.isOpen = false
                panel.ignoresMouseEvents = true
                panel.alphaValue = 1
                update()
            }
            panel.orderFrontRegardless() // also the first show; idempotent, no key change
        }
    }
}

extension NSScreen {
    var displayID: UInt32? { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
}
