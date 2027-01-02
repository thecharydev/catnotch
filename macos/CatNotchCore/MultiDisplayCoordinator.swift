import Foundation

/// Visual layout mode for the closed Notch on external displays without a hardware camera cutout.
public enum ExternalBarLayout: String, Codable, CaseIterable, Sendable {
    case balancedGlance
    case compactPill
}

/// Which display(s) auto-expand (peek) when an AI agent request or finished banner arrives.
public enum AgentNotificationDisplay: String, Codable, CaseIterable, Sendable {
    case activeDisplay
    case primaryDisplay
    case allDisplays
}

/// Single-pass focus reconciliation plan across all Notch displays.
public struct FocusTransferPlan: Equatable, Sendable {
    /// Display that should acquire key focus, or `nil` if no display should acquire focus.
    public var acquireDisplayID: UInt32?
    /// Displays that should release key focus.
    public var releaseDisplayIDs: [UInt32]
    /// Whether the controller should capture the current external frontmost app before acquiring focus.
    public var shouldCapturePreviousFrontApp: Bool
    /// Whether the controller should restore the previously captured external frontmost app after releasing focus.
    public var shouldRestorePreviousFrontApp: Bool

    public init(
        acquireDisplayID: UInt32? = nil,
        releaseDisplayIDs: [UInt32] = [],
        shouldCapturePreviousFrontApp: Bool = false,
        shouldRestorePreviousFrontApp: Bool = false
    ) {
        self.acquireDisplayID = acquireDisplayID
        self.releaseDisplayIDs = releaseDisplayIDs
        self.shouldCapturePreviousFrontApp = shouldCapturePreviousFrontApp
        self.shouldRestorePreviousFrontApp = shouldRestorePreviousFrontApp
    }
}

/// Pure, testable state machine coordinating active focus, peeking display selection,
/// and external app focus capture/restoration across multiple displays.
public struct MultiDisplayCoordinator: Equatable, Sendable {
    /// The single display currently holding interactive/keyboard focus.
    public private(set) var activeDisplayID: UInt32?
    /// The single display eligible to auto-expand for agent requests when `agentNotificationDisplay == .activeDisplay`.
    public private(set) var peekingDisplayID: UInt32?
    /// Whether an external frontmost app was captured when Notch focus began.
    public private(set) var hasCapturedExternalApp: Bool = false

    private var lastWantedDisplays: Set<UInt32> = []
    /// The primary display could not show the prompt, so another one has it.
    private var peekFellBack = false

    public init(
        activeDisplayID: UInt32? = nil,
        peekingDisplayID: UInt32? = nil,
        hasCapturedExternalApp: Bool = false
    ) {
        self.activeDisplayID = activeDisplayID
        self.peekingDisplayID = peekingDisplayID
        self.hasCapturedExternalApp = hasCapturedExternalApp
    }

    public struct SyncResult: Equatable, Sendable {
        public let droppedActiveExternalSession: Bool

        public init(droppedActiveExternalSession: Bool = false) {
            self.droppedActiveExternalSession = droppedActiveExternalSession
        }
    }

    /// Reconciles coordinator state against the currently connected target displays,
    /// clearing `activeDisplayID` and `peekingDisplayID` if their displays disconnected.
    @discardableResult
    public mutating func sync(targetDisplays: [UInt32], primaryDisplay: UInt32?) -> SyncResult {
        let connected = Set(targetDisplays)
        var droppedActiveExternal = false
        if let active = activeDisplayID, !connected.contains(active) {
            activeDisplayID = nil
            droppedActiveExternal = hasCapturedExternalApp
            hasCapturedExternalApp = false
        }
        if let peeking = peekingDisplayID, !connected.contains(peeking) {
            peekingDisplayID = nil
        }
        lastWantedDisplays.formIntersection(connected)
        _ = primaryDisplay
        return SyncResult(droppedActiveExternalSession: droppedActiveExternal)
    }

    /// Clears the cached peeking display so the next notification re-evaluates the best display.
    public mutating func clearPeekingDisplay() {
        peekingDisplayID = nil
        peekFellBack = false
    }

    /// Resolves which display should auto-expand for an agent notification.
    ///
    /// Resolution order for `.activeDisplay`:
    /// 1. Existing `peekingDisplayID` if still in `targets`
    /// 2. `activeDisplayID` if in `targets`
    /// 3. `cursorDisplay` if in `targets`
    /// 4. `primary` if in `targets`
    /// 5. First display in `targets`
    @discardableResult
    public mutating func resolvePeekingDisplay(
        mode: AgentNotificationDisplay,
        targets: [UInt32],
        primary: UInt32?,
        cursorDisplay: UInt32?
    ) -> UInt32? {
        guard !targets.isEmpty else {
            peekingDisplayID = nil
            return nil
        }

        if mode != .primaryDisplay { peekFellBack = false }

        switch mode {
        case .primaryDisplay:
            // A prompt that moved off a hidden primary stays until answered, not yanked back mid read.
            if peekFellBack, let existing = peekingDisplayID, targets.contains(existing) { return existing }
            let resolved = (primary.flatMap { targets.contains($0) ? $0 : nil }) ?? targets.first
            peekFellBack = resolved != primary
            peekingDisplayID = resolved
            return resolved
        case .allDisplays:
            let resolved = (primary.flatMap { targets.contains($0) ? $0 : nil }) ?? targets.first
            peekingDisplayID = resolved
            return resolved
        case .activeDisplay:
            if let existing = peekingDisplayID, targets.contains(existing) {
                return existing
            }
            if let active = activeDisplayID, targets.contains(active) {
                peekingDisplayID = active
                return active
            }
            if let cursor = cursorDisplay, targets.contains(cursor) {
                peekingDisplayID = cursor
                return cursor
            }
            if let primary, targets.contains(primary) {
                peekingDisplayID = primary
                return primary
            }
            let first = targets.first
            peekingDisplayID = first
            return first
        }
    }

    /// Returns whether `displayID` should auto-expand for an agent notification under `mode`.
    /// `hidden` displays (a full screen app fills them) are never chosen, and nothing is chosen while nothing waits.
    public mutating func shouldAutoPeek(
        displayID: UInt32,
        mode: AgentNotificationDisplay,
        targets: [UInt32],
        primary: UInt32?,
        cursorDisplay: UInt32?,
        hidden: Set<UInt32> = [],
        waiting: Bool = true
    ) -> Bool {
        let visible = targets.filter { !hidden.contains($0) }
        guard waiting, visible.contains(displayID) else { return false }
        switch mode {
        case .allDisplays:
            return true
        case .primaryDisplay, .activeDisplay:
            return resolvePeekingDisplay(
                mode: mode,
                targets: visible,
                primary: primary,
                cursorDisplay: cursorDisplay
            ) == displayID
        }
    }

    /// Evaluates which display should own key focus in a single pass.
    ///
    /// Never restores `previousFrontApp` during a display-to-display transfer, and only
    /// captures `previousFrontApp` when transitioning from no active display to an active display.
    public mutating func reconcileFocus(
        wantedByDisplay: [UInt32: Bool],
        independentMode: Bool,
        explicitDisplayID: UInt32? = nil
    ) -> FocusTransferPlan {
        let wanting = wantedByDisplay
            .filter(\.value)
            .map(\.key)
            .sorted()
        let wantingSet = Set(wanting)
        let previousActive = activeDisplayID

        defer { lastWantedDisplays = wantingSet }

        guard !wanting.isEmpty else {
            guard let previousActive else {
                return FocusTransferPlan()
            }
            activeDisplayID = nil
            let shouldRestore = hasCapturedExternalApp
            hasCapturedExternalApp = false
            return FocusTransferPlan(
                acquireDisplayID: nil,
                releaseDisplayIDs: [previousActive],
                shouldCapturePreviousFrontApp: false,
                shouldRestorePreviousFrontApp: shouldRestore
            )
        }

        if let explicitDisplayID, wantingSet.contains(explicitDisplayID) {
            if let previousActive {
                if previousActive == explicitDisplayID {
                    return FocusTransferPlan()
                }
                activeDisplayID = explicitDisplayID
                return FocusTransferPlan(
                    acquireDisplayID: explicitDisplayID,
                    releaseDisplayIDs: [previousActive],
                    shouldCapturePreviousFrontApp: false,
                    shouldRestorePreviousFrontApp: false
                )
            } else {
                activeDisplayID = explicitDisplayID
                let shouldCapture = !hasCapturedExternalApp
                hasCapturedExternalApp = true
                return FocusTransferPlan(
                    acquireDisplayID: explicitDisplayID,
                    releaseDisplayIDs: [],
                    shouldCapturePreviousFrontApp: shouldCapture,
                    shouldRestorePreviousFrontApp: false
                )
            }
        }

        if let previousActive {
            // In independent mode, a display that newly starts wanting focus takes ownership
            // from the previous display without restoring the external app.
            if independentMode,
               let newlyWanting = wanting.first(where: { !lastWantedDisplays.contains($0) && $0 != previousActive }) {
                activeDisplayID = newlyWanting
                return FocusTransferPlan(
                    acquireDisplayID: newlyWanting,
                    releaseDisplayIDs: [previousActive],
                    shouldCapturePreviousFrontApp: false,
                    shouldRestorePreviousFrontApp: false
                )
            }

            if wantingSet.contains(previousActive) {
                return FocusTransferPlan()
            }

            // Previous active display stopped wanting focus while another display wants it:
            // transfer directly without restoring previousFrontApp.
            let nextActive = wanting[0]
            activeDisplayID = nextActive
            return FocusTransferPlan(
                acquireDisplayID: nextActive,
                releaseDisplayIDs: [previousActive],
                shouldCapturePreviousFrontApp: false,
                shouldRestorePreviousFrontApp: false
            )
        }

        // Transitioning from no active display to an active display.
        let nextActive = wanting[0]
        activeDisplayID = nextActive
        let shouldCapture = !hasCapturedExternalApp
        hasCapturedExternalApp = true
        return FocusTransferPlan(
            acquireDisplayID: nextActive,
            releaseDisplayIDs: [],
            shouldCapturePreviousFrontApp: shouldCapture,
            shouldRestorePreviousFrontApp: false
        )
    }
}
