import Testing
@testable import CatNotchCore

@Suite("NotchFocus")
struct NotchFocusTests {
    @Test func hoverEntryAcquiresFocusImmediatelyAndIsIdempotent() {
        var state = NotchFocusState()

        // Closed: no action.
        #expect(state.evaluate(NotchFocusInput(isOpen: false, pointerHitsInteractiveArea: false)) == .none)

        // Cursor enters interactive area: acquires immediately.
        let enter = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)
        #expect(state.evaluate(enter) == .acquire)
        #expect(state.hasFocus == true)

        // Subsequent mouse moves while inside and key: no redundant acquire.
        let stay = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: true)
        #expect(state.evaluate(stay) == .none)
    }

    @Test func hoverExitReleasesFocusImmediatelyEvenWhileStillOpenOrAnimating() {
        var state = NotchFocusState()
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)

        // Cursor leaves interactive area while isOpen is still true (LeaveIntent delay or collapse animation).
        let exitWhileOpen = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: true)
        #expect(state.evaluate(exitWhileOpen) == .release)
        #expect(state.hasFocus == false)

        // Subsequent ticks while still collapsing: no redundant release.
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: false)) == .none)
    }

    @Test func rapidEnterExitReenterWorksCleanly() {
        var state = NotchFocusState()

        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: true)) == .release)
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)
        #expect(state.hasFocus == true)
    }

    @Test func autoOpenedAINotificationDoesNotStealFocusUntilHoveredAndReleasesOnExit() {
        var state = NotchFocusState()

        // Peek notification appears while cursor is in another app.
        let peekNoHover = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: false)
        #expect(state.evaluate(peekNoHover) == .none)
        #expect(state.hasFocus == false)

        // Cursor moves onto the peek notification: acquires focus.
        let peekHovered = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)
        #expect(state.evaluate(peekHovered) == .acquire)
        #expect(state.hasFocus == true)

        // Cursor leaves the peek notification while notification is still waiting (isOpen remains true): releases immediately.
        let peekLeft = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: true)
        #expect(state.evaluate(peekLeft) == .release)
        #expect(state.hasFocus == false)
    }

    @Test func externalFocusLossDoesNotStealFocusBackUntilReentryOrShortcut() {
        var state = NotchFocusState()
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)

        // User Cmd+Tabs or clicks another app while cursor is still over the Notch.
        state.externalResign()
        #expect(state.suppressedUntilReentry == true)
        #expect(state.hasFocus == false)

        // Pointer moves slightly inside the Notch: must NOT steal focus back.
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .none)

        // Pointer leaves the Notch: suppression clears.
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, isPanelKey: false)) == .none)
        #expect(state.suppressedUntilReentry == false)

        // Pointer re-enters: acquires focus again.
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)

        // Explicit shortcut also clears suppression even without leaving.
        state.externalResign()
        state.requestExplicitFocus()
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPinned: true, isPanelKey: false)) == .acquire)
    }

    @Test func childPresentationHoldsWithoutStealingKeyOrReleasing() {
        var state = NotchFocusState()
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)

        // Menu / QuickLook / popover opens and takes key (so isPanelKey becomes false), cursor may move onto menu outside hit area.
        let childOpen = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, hasChildPresentation: true, isPanelKey: false)
        #expect(state.evaluate(childOpen) == .none)

        // Child closes while cursor is outside: releases immediately.
        let childClosedOutside = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: false, hasChildPresentation: false, isPanelKey: false)
        #expect(state.evaluate(childClosedOutside) == .release)
    }

    @Test func incomingFileDragDefersFocusUntilDrop() {
        var state = NotchFocusState()

        // Dragging file from Finder over closed/open Notch: don't steal key mid-drag.
        let draggingIn = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isIncomingFileDrag: true, isPanelKey: false)
        #expect(state.evaluate(draggingIn) == .none)

        // File dropped and cursor remains inside: acquires focus.
        let dropped = NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isIncomingFileDrag: false, isPanelKey: false)
        #expect(state.evaluate(dropped) == .acquire)
    }

    @Test func hiddenPanelReleasesAndResets() {
        var state = NotchFocusState()
        #expect(state.evaluate(NotchFocusInput(isOpen: true, pointerHitsInteractiveArea: true, isPanelKey: false)) == .acquire)

        let hidden = NotchFocusInput(isVisible: false, isOpen: false, pointerHitsInteractiveArea: true, isPanelKey: true)
        #expect(state.evaluate(hidden) == .release)
        #expect(state.hasFocus == false)
        #expect(state.suppressedUntilReentry == false)
    }
}
