import CoreGraphics
import Foundation

/// Snapshot of panel and pointer state used to decide whether a Notch panel should hold keyboard focus.
public struct NotchFocusInput: Equatable, Sendable {
    public var isVisible: Bool
    public var isOpen: Bool
    public var pointerHitsInteractiveArea: Bool
    public var isPinned: Bool
    public var isLaunchExperience: Bool
    /// Active drag interaction owned by the Notch (Home tile reorder or outgoing file drag).
    public var hasInteractionHold: Bool
    /// Active child presentation owned by the Notch (NSMenu, popover/child window, sheet, or Quick Look).
    public var hasChildPresentation: Bool
    /// File drag coming from another application toward the Notch.
    public var isIncomingFileDrag: Bool
    public var isPanelKey: Bool
    /// The Notch is open to an alert card alone: it came by itself, the user did not open it.
    public var isAlert: Bool
    public var pointer: CGPoint

    public init(
        isVisible: Bool = true,
        isOpen: Bool = false,
        pointerHitsInteractiveArea: Bool = false,
        isPinned: Bool = false,
        isLaunchExperience: Bool = false,
        hasInteractionHold: Bool = false,
        hasChildPresentation: Bool = false,
        isIncomingFileDrag: Bool = false,
        isPanelKey: Bool = false,
        isAlert: Bool = false,
        pointer: CGPoint = .zero
    ) {
        self.isVisible = isVisible
        self.isOpen = isOpen
        self.pointerHitsInteractiveArea = pointerHitsInteractiveArea
        self.isPinned = isPinned
        self.isLaunchExperience = isLaunchExperience
        self.hasInteractionHold = hasInteractionHold
        self.hasChildPresentation = hasChildPresentation
        self.isIncomingFileDrag = isIncomingFileDrag
        self.isPanelKey = isPanelKey
        self.isAlert = isAlert
        self.pointer = pointer
    }
}

/// Transition returned by `NotchFocusState.evaluate(_:)`.
public enum NotchFocusAction: Equatable, Sendable {
    case none
    case acquire
    case release
}

/// Centralized hover-based keyboard focus state machine for a single `NotchPanel`.
///
/// Key invariants:
/// - Hovering the interactive Notch area (including an AI peek card once the pointer moves onto it) acquires key focus
///   immediately without activating the application.
/// - An alert card that appears (or grows) under a resting pointer is not a hover: it takes the keyboard only
///   once the pointer moves (specs 0002 AC-3, 0005 AC-10, 0040 AC-1).
/// - Leaving the interactive Notch area releases key focus immediately, independently of any visual
///   collapse delay (`LeaveIntent`) or close animation.
/// - External focus loss (user switching apps or clicking another window) suppresses re-acquiring focus
///   until the cursor leaves and re-enters or the user explicitly invokes the keyboard shortcut.
/// - Child presentations (menus, popovers, sheets, Quick Look) hold focus without stealing key status
///   away from the child window/menu.
public struct NotchFocusState: Equatable, Sendable {
    public private(set) var hasFocus = false
    public private(set) var suppressedUntilReentry = false
    /// Where the pointer was when an alert card was last seen away from it, or first seen under it.
    private var restingPointer: CGPoint?

    public init() {}

    /// Evaluates the next focus action for the current panel and pointer state.
    public mutating func evaluate(_ input: NotchFocusInput) -> NotchFocusAction {
        guard input.isVisible, input.isOpen else {
            suppressedUntilReentry = false
            restingPointer = nil
            if hasFocus || input.isPanelKey {
                hasFocus = false
                return .release
            }
            hasFocus = false
            return .none
        }

        if !input.pointerHitsInteractiveArea && !input.isPinned && !input.isLaunchExperience && !input.hasInteractionHold && !input.hasChildPresentation {
            suppressedUntilReentry = false
        }

        // While a menu, popover, sheet, or Quick Look panel is active, neither steal key from it nor release to another app.
        if input.hasChildPresentation {
            return .none
        }

        if !input.isAlert {
            restingPointer = nil
        } else if restingPointer == nil || !input.pointerHitsInteractiveArea {
            restingPointer = input.pointer
        }
        // Already holding (or clicked into) the keyboard, a still pointer keeps it.
        let resting = !hasFocus && !input.isPanelKey && input.pointer == restingPointer
        let interactiveHover = input.pointerHitsInteractiveArea && !input.isIncomingFileDrag && !resting
        let wantsFocus = interactiveHover || input.isPinned || input.isLaunchExperience || input.hasInteractionHold

        if wantsFocus {
            if suppressedUntilReentry {
                hasFocus = false
                return input.isPanelKey ? .release : .none
            }
            if !hasFocus || !input.isPanelKey {
                hasFocus = true
                return .acquire
            }
            return .none
        }

        if hasFocus || input.isPanelKey {
            hasFocus = false
            return .release
        }
        return .none
    }

    /// Called when another app or window takes key focus while the panel was key.
    /// Prevents stealing focus back while the pointer remains over the Notch.
    public mutating func externalResign() {
        hasFocus = false
        suppressedUntilReentry = true
    }

    /// Called when the user explicitly requests Notch focus (e.g. keyboard shortcut or launch experience).
    public mutating func requestExplicitFocus() {
        suppressedUntilReentry = false
    }

    /// Resets focus state when the panel is hidden (e.g. over a fullscreen app).
    public mutating func reset() {
        hasFocus = false
        suppressedUntilReentry = false
        restingPointer = nil
    }
}
