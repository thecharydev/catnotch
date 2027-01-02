import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .multiDisplay))
struct MultiDisplayCoordinatorUnitTests {

@Test func initialFocusAcquisitionCapturesExternalApp() {
    var coordinator = MultiDisplayCoordinator()
    let plan = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false], independentMode: true)

    #expect(plan == FocusTransferPlan(
        acquireDisplayID: 1,
        releaseDisplayIDs: [],
        shouldCapturePreviousFrontApp: true,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 1)
    #expect(coordinator.hasCapturedExternalApp)

    // Subsequent pass with the same display wanting focus is a no-op.
    let steadyPlan = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false], independentMode: true)
    #expect(steadyPlan == FocusTransferPlan())
}

@Test func displayToDisplayTransferNeverRestoresExternalApp() {
    var coordinator = MultiDisplayCoordinator()
    _ = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false], independentMode: true)

    // Pointer moves from display 1 to display 2 in a single pass.
    let transferPlan = coordinator.reconcileFocus(wantedByDisplay: [1: false, 2: true], independentMode: true)
    #expect(transferPlan == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [1],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)
    #expect(coordinator.hasCapturedExternalApp)

    // Pointer leaves display 2 completely -> now restore external app.
    let releasePlan = coordinator.reconcileFocus(wantedByDisplay: [1: false, 2: false], independentMode: true)
    #expect(releasePlan == FocusTransferPlan(
        acquireDisplayID: nil,
        releaseDisplayIDs: [2],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: true
    ))
    #expect(coordinator.activeDisplayID == nil)
    #expect(!coordinator.hasCapturedExternalApp)
}

@Test func independentModeTransfersToNewlyWantingDisplayWithoutPingPong() {
    var coordinator = MultiDisplayCoordinator()
    _ = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false], independentMode: true)

    // Display 1 is still wanting (e.g. pinned) while display 2 newly wants focus.
    let transferPlan = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: true], independentMode: true)
    #expect(transferPlan == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [1],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)

    // Next pass with both still true must not ping-pong back to display 1.
    let steadyPlan = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: true], independentMode: true)
    #expect(steadyPlan == FocusTransferPlan())
    #expect(coordinator.activeDisplayID == 2)
}

@Test func synchronizedModeKeepsActiveDisplayUntilItReleases() {
    var coordinator = MultiDisplayCoordinator()
    _ = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false], independentMode: false)

    // In synchronized mode, display 2 becoming true does not steal focus from display 1.
    let stayPlan = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: true], independentMode: false)
    #expect(stayPlan == FocusTransferPlan())
    #expect(coordinator.activeDisplayID == 1)

    // Once display 1 releases, focus transfers to display 2 without restoring external app.
    let handoffPlan = coordinator.reconcileFocus(wantedByDisplay: [1: false, 2: true], independentMode: false)
    #expect(handoffPlan == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [1],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)
}

@Test func syncClearsDisconnectedActiveAndPeekingDisplays() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: 3, hasCapturedExternalApp: true)

    // Both still connected -> preserved.
    coordinator.sync(targetDisplays: [1, 2, 3], primaryDisplay: 1)
    #expect(coordinator.activeDisplayID == 2)
    #expect(coordinator.peekingDisplayID == 3)
    #expect(coordinator.hasCapturedExternalApp)

    // Display 2 disconnects, display 3 stays -> only activeDisplayID cleared.
    coordinator.sync(targetDisplays: [1, 3], primaryDisplay: 1)
    #expect(coordinator.activeDisplayID == nil)
    #expect(coordinator.peekingDisplayID == 3)
    #expect(!coordinator.hasCapturedExternalApp)

    // Display 3 disconnects -> peekingDisplayID cleared.
    coordinator.sync(targetDisplays: [1], primaryDisplay: 1)
    #expect(coordinator.peekingDisplayID == nil)
}

@Test func resolvePeekingDisplayFollowsPriorityOrder() {
    // 1. Existing peekingDisplayID wins if still connected.
    var withExisting = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: 3)
    #expect(withExisting.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2, 3], primary: 1, cursorDisplay: 1) == 3)

    // 2. activeDisplayID wins over cursor and primary when no peekingDisplayID is set.
    var withActive = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: nil)
    #expect(withActive.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2, 3], primary: 1, cursorDisplay: 3) == 2)

    // 3. cursorDisplay wins over primary when neither peeking nor active is set.
    var withCursor = MultiDisplayCoordinator()
    #expect(withCursor.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2, 3], primary: 1, cursorDisplay: 3) == 3)

    // 4. primary wins when cursor is absent or disconnected.
    var withPrimary = MultiDisplayCoordinator()
    #expect(withPrimary.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2, 3], primary: 2, cursorDisplay: 99) == 2)

    // 5. Fallback to first target display.
    var withFallback = MultiDisplayCoordinator()
    #expect(withFallback.resolvePeekingDisplay(mode: .activeDisplay, targets: [10, 20], primary: 99, cursorDisplay: nil) == 10)

    // 6. Empty targets returns nil.
    #expect(withFallback.resolvePeekingDisplay(mode: .activeDisplay, targets: [], primary: 1, cursorDisplay: 1) == nil)
}

@Test func clearPeekingDisplayAllowsReevaluation() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: nil, peekingDisplayID: 1)
    #expect(coordinator.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2) == 1)

    coordinator.clearPeekingDisplay()
    #expect(coordinator.peekingDisplayID == nil)
    #expect(coordinator.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2) == 2)
}

@Test func shouldAutoPeekRespectsNotificationModes() {
    var activeMode = MultiDisplayCoordinator(activeDisplayID: 2)
    let activeDisplay1 = activeMode.shouldAutoPeek(displayID: 1, mode: .activeDisplay, targets: [1, 2], primary: 1, cursorDisplay: 1)
    let activeDisplay2 = activeMode.shouldAutoPeek(displayID: 2, mode: .activeDisplay, targets: [1, 2], primary: 1, cursorDisplay: 1)
    #expect(!activeDisplay1)
    #expect(activeDisplay2)

    var primaryMode = MultiDisplayCoordinator(activeDisplayID: 2)
    let primaryDisplay1 = primaryMode.shouldAutoPeek(displayID: 1, mode: .primaryDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2)
    let primaryDisplay2 = primaryMode.shouldAutoPeek(displayID: 2, mode: .primaryDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2)
    #expect(primaryDisplay1)
    #expect(!primaryDisplay2)

    var allMode = MultiDisplayCoordinator()
    let allDisplay1 = allMode.shouldAutoPeek(displayID: 1, mode: .allDisplays, targets: [1, 2], primary: 1, cursorDisplay: 1)
    let allDisplay2 = allMode.shouldAutoPeek(displayID: 2, mode: .allDisplays, targets: [1, 2], primary: 1, cursorDisplay: 1)
    let allDisplay99 = allMode.shouldAutoPeek(displayID: 99, mode: .allDisplays, targets: [1, 2], primary: 1, cursorDisplay: 1)
    #expect(allDisplay1)
    #expect(allDisplay2)
    #expect(!allDisplay99)
}

/// The displays that auto-expand when every panel asks, as `NotchPanel.update()` does.
private func peeking(
    _ coordinator: inout MultiDisplayCoordinator, _ mode: AgentNotificationDisplay,
    targets: [UInt32] = [1, 2], hidden: Set<UInt32> = [], cursor: UInt32 = 1, waiting: Bool = true
) -> [UInt32] {
    targets.filter {
        coordinator.shouldAutoPeek(displayID: $0, mode: mode, targets: targets, primary: 1, cursorDisplay: cursor, hidden: hidden, waiting: waiting)
    }
}

@Test func promptSkipsTheHiddenDisplayUnderThePointer() {
    var active = MultiDisplayCoordinator()
    #expect(peeking(&active, .activeDisplay, hidden: [1], cursor: 1) == [2])
    var all = MultiDisplayCoordinator()
    #expect(peeking(&all, .allDisplays, targets: [1, 2, 3], hidden: [1]) == [2, 3])
}

@Test func hiddenPrimaryFallsBackAndTheMovedPromptStaysPut() {
    var coordinator = MultiDisplayCoordinator()
    #expect(peeking(&coordinator, .primaryDisplay, hidden: [1]) == [2])
    // Full screen ends while it waits: it is not taken from the display it is being read on.
    #expect(peeking(&coordinator, .primaryDisplay) == [2])
    // Answered: the next one is on the primary again.
    coordinator.clearPeekingDisplay()
    #expect(peeking(&coordinator, .primaryDisplay) == [1])
}

@Test func fullScreenMovesTheShownPromptOnceAndEndingItAddsNoSecondOne() {
    var coordinator = MultiDisplayCoordinator()
    #expect(peeking(&coordinator, .activeDisplay, cursor: 1) == [1])
    #expect(peeking(&coordinator, .activeDisplay, hidden: [1], cursor: 1) == [2])
    #expect(peeking(&coordinator, .activeDisplay, cursor: 1) == [2])
}

@Test func promptWaitsWhileEveryDisplayIsHidden() {
    for mode in AgentNotificationDisplay.allCases {
        var several = MultiDisplayCoordinator()
        #expect(peeking(&several, mode, hidden: [1, 2]) == [])
        #expect(peeking(&several, mode, hidden: [1]) == [2])
        var single = MultiDisplayCoordinator()
        #expect(peeking(&single, mode, targets: [1], hidden: [1]) == [])
        #expect(peeking(&single, mode, targets: [1]) == [1])
    }
}

@Test func unpluggingTheShowingDisplayMovesThePromptToAVisibleOne() {
    var coordinator = MultiDisplayCoordinator()
    #expect(peeking(&coordinator, .activeDisplay, targets: [1, 2, 3], cursor: 2) == [2])
    coordinator.sync(targetDisplays: [1, 3], primaryDisplay: 1)
    #expect(peeking(&coordinator, .activeDisplay, targets: [1, 3], hidden: [1], cursor: 1) == [3])
}

@Test func nothingWaitingDoesNotPinTheNextPromptToADisplay() {
    var coordinator = MultiDisplayCoordinator()
    // The panels keep asking on every pointer move; with nothing to show that must not pick a display.
    #expect(peeking(&coordinator, .activeDisplay, cursor: 1, waiting: false) == [])
    #expect(peeking(&coordinator, .activeDisplay, cursor: 2) == [2])
}

@Test func rapidCursorMovementAcrossThreeDisplaysPreservesExternalAppUntilExit() {
    var coordinator = MultiDisplayCoordinator()

    // Enter display 1 -> captures external app once.
    let enter1 = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false, 3: false], independentMode: true)
    #expect(enter1 == FocusTransferPlan(
        acquireDisplayID: 1,
        releaseDisplayIDs: [],
        shouldCapturePreviousFrontApp: true,
        shouldRestorePreviousFrontApp: false
    ))

    // Rapidly hop 1 -> 2 (even with overlap while 1's leave timer hasn't settled).
    let hop1To2 = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: true, 3: false], independentMode: true)
    #expect(hop1To2 == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [1],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)
    #expect(coordinator.hasCapturedExternalApp)

    // Rapidly hop 2 -> 3.
    let hop2To3 = coordinator.reconcileFocus(wantedByDisplay: [1: false, 2: false, 3: true], independentMode: true)
    #expect(hop2To3 == FocusTransferPlan(
        acquireDisplayID: 3,
        releaseDisplayIDs: [2],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 3)
    #expect(coordinator.hasCapturedExternalApp)

    // Exit display 3 -> now restore the original external app.
    let exit3 = coordinator.reconcileFocus(wantedByDisplay: [1: false, 2: false, 3: false], independentMode: true)
    #expect(exit3 == FocusTransferPlan(
        acquireDisplayID: nil,
        releaseDisplayIDs: [3],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: true
    ))
    #expect(coordinator.activeDisplayID == nil)
    #expect(!coordinator.hasCapturedExternalApp)
}

@Test func disconnectOfActiveDisplayFallsBackToAvailableDisplay() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: 2, hasCapturedExternalApp: true)

    // Display 2 disconnects while displays 1 and 3 remain connected.
    coordinator.sync(targetDisplays: [1, 3], primaryDisplay: 1)
    #expect(coordinator.activeDisplayID == nil)
    #expect(coordinator.peekingDisplayID == nil)
    #expect(!coordinator.hasCapturedExternalApp)

    // Peeking falls back cleanly to cursor/primary among remaining targets.
    let nextPeek = coordinator.resolvePeekingDisplay(mode: .activeDisplay, targets: [1, 3], primary: 1, cursorDisplay: 3)
    #expect(nextPeek == 3)

    // Focus acquisition on remaining display 3 captures external app cleanly.
    let acquire3 = coordinator.reconcileFocus(wantedByDisplay: [1: false, 3: true], independentMode: true)
    #expect(acquire3 == FocusTransferPlan(
        acquireDisplayID: 3,
        releaseDisplayIDs: [],
        shouldCapturePreviousFrontApp: true,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 3)
}

@Test func synchronizedModeFallbackAfterActiveDisconnectAcquiresLowestWantingDisplay() {
    var coordinator = MultiDisplayCoordinator()
    _ = coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: false, 3: false], independentMode: false)

    // In synchronized mode, displays 2 and 3 wanting focus do not steal from display 1.
    #expect(coordinator.reconcileFocus(wantedByDisplay: [1: true, 2: true, 3: true], independentMode: false) == FocusTransferPlan())
    #expect(coordinator.activeDisplayID == 1)

    // If display 1 disconnects while 2 and 3 still want focus, sync clears 1 and next reconcile falls back to 2.
    coordinator.sync(targetDisplays: [2, 3], primaryDisplay: 2)
    #expect(coordinator.activeDisplayID == nil)
    let fallbackPlan = coordinator.reconcileFocus(wantedByDisplay: [2: true, 3: true], independentMode: false)
    #expect(fallbackPlan == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [],
        shouldCapturePreviousFrontApp: true,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)
}

@Test func explicitDisplayIDForcesFocusTransferInSynchronizedMode() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 1, hasCapturedExternalApp: true)
    let plan = coordinator.reconcileFocus(
        wantedByDisplay: [1: true, 2: true],
        independentMode: false,
        explicitDisplayID: 2
    )
    #expect(plan == FocusTransferPlan(
        acquireDisplayID: 2,
        releaseDisplayIDs: [1],
        shouldCapturePreviousFrontApp: false,
        shouldRestorePreviousFrontApp: false
    ))
    #expect(coordinator.activeDisplayID == 2)
}

@Test func syncReportsDroppedActiveExternalSessionOnDisconnect() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: 2, hasCapturedExternalApp: true)
    let result = coordinator.sync(targetDisplays: [1], primaryDisplay: 1)
    #expect(result.droppedActiveExternalSession)
    #expect(coordinator.activeDisplayID == nil)
    #expect(!coordinator.hasCapturedExternalApp)
}

@Test func switchingNotificationModeOverridesExistingPeekingDisplay() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 2, peekingDisplayID: 2)
    let primaryPeek = coordinator.resolvePeekingDisplay(mode: .primaryDisplay, targets: [1, 2], primary: 1, cursorDisplay: 2)
    #expect(primaryPeek == 1)
    #expect(coordinator.peekingDisplayID == 1)
}

@Test func syncWithEmptyTargetDisplaysClearsAllDisplaysAndReportsDrop() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 1, peekingDisplayID: 2, hasCapturedExternalApp: true)
    let result = coordinator.sync(targetDisplays: [], primaryDisplay: nil)
    #expect(result.droppedActiveExternalSession)
    #expect(coordinator.activeDisplayID == nil)
    #expect(coordinator.peekingDisplayID == nil)
    #expect(!coordinator.hasCapturedExternalApp)
}

@Test func reconcileFocusIgnoresDisconnectedExplicitDisplayID() {
    var coordinator = MultiDisplayCoordinator(activeDisplayID: 1, hasCapturedExternalApp: true)
    let plan = coordinator.reconcileFocus(
        wantedByDisplay: [1: true, 2: false],
        independentMode: false,
        explicitDisplayID: 99
    )
    #expect(plan == FocusTransferPlan())
    #expect(coordinator.activeDisplayID == 1)
}
}
