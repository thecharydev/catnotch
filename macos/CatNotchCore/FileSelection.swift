import Foundation

/// Shared Finder-style selection, anchor, and keyboard-focus state for Files and Screenshots.
public struct FileSelectionState<ID: Hashable & Sendable>: Equatable, Sendable {
    public var selected: Set<ID> = []
    public var anchor: ID?
    public var focused: ID?

    public init(selected: Set<ID> = [], anchor: ID? = nil, focused: ID? = nil) {
        self.selected = selected
        self.anchor = anchor
        self.focused = focused
    }

    /// Handles a primary click on `id`.
    /// - Plain click: selects only `id` and sets anchor/focus.
    /// - Cmd+Click: toggles `id` in selection and sets anchor/focus.
    /// - Shift+Click: selects consecutive range from `anchor` to `id` (or unions with `selected` if Cmd is also held).
    public mutating func click(id: ID, command: Bool, shift: Bool, orderedIDs: [ID]) {
        if shift, let anchor, let anchorIdx = orderedIDs.firstIndex(of: anchor), let targetIdx = orderedIDs.firstIndex(of: id) {
            let low = min(anchorIdx, targetIdx)
            let high = max(anchorIdx, targetIdx)
            let range = Set(orderedIDs[low...high])
            if command {
                selected.formUnion(range)
            } else {
                selected = range
            }
            focused = id
        } else if command {
            selected.formSymmetricDifference([id])
            anchor = id
            focused = id
        } else {
            selected = [id]
            anchor = id
            focused = id
        }
    }

    /// Handles a secondary (right) click on `id`: preserves multi-selection if `id` is already selected,
    /// otherwise selects only `id`.
    public mutating func rightClick(id: ID) {
        if !selected.contains(id) {
            selected = [id]
            anchor = id
        }
        focused = id
    }

    public mutating func selectAll(_ orderedIDs: [ID]) {
        selected = Set(orderedIDs)
        anchor = orderedIDs.first
        focused = orderedIDs.first
    }

    public func allSelected(_ orderedIDs: [ID]) -> Bool {
        !orderedIDs.isEmpty && orderedIDs.allSatisfy { selected.contains($0) }
    }

    /// Selects every item in `orderedIDs`, or clears the selection when all items are already selected.
    public mutating func toggleSelectAll(_ orderedIDs: [ID]) {
        if allSelected(orderedIDs) {
            clear()
        } else {
            selectAll(orderedIDs)
        }
    }

    public mutating func clear() {
        selected.removeAll()
        anchor = nil
        focused = nil
    }

    public mutating func prune(validIDs: Set<ID>) {
        selected.formIntersection(validIDs)
        if let anchor, !validIDs.contains(anchor) { self.anchor = nil }
        if let focused, !validIDs.contains(focused) { self.focused = nil }
    }

    /// Moves keyboard focus (and selection) by arrow key.
    /// - Parameter columns: `1` for a single horizontal row (Left/Right move by 1; Up/Down are no-ops),
    ///   or the grid column count `>= 1` when expanded.
    /// - Returns: `true` if focus/selection changed or an item was targeted.
    @discardableResult
    public mutating func navigate(direction: NotchKey, extend: Bool, orderedIDs: [ID], columns: Int, isHorizontalRow: Bool) -> Bool {
        guard !orderedIDs.isEmpty else { return false }
        let current = focused ?? orderedIDs.first(where: { selected.contains($0) })
        guard let current, let currentIdx = orderedIDs.firstIndex(of: current) else {
            let initial: ID? = switch direction {
            case .left, .up: orderedIDs.last
            case .right, .down: orderedIDs.first
            case .escape: nil
            }
            guard let initial else { return false }
            selected = [initial]
            anchor = initial
            focused = initial
            return true
        }

        let delta: Int? = switch direction {
        case .left: -1
        case .right: 1
        case .up: isHorizontalRow ? nil : -max(1, columns)
        case .down: isHorizontalRow ? nil : max(1, columns)
        case .escape: nil
        }
        guard let delta else { return false }

        let nextIdx = min(max(currentIdx + delta, 0), orderedIDs.count - 1)
        let nextID = orderedIDs[nextIdx]

        if extend {
            let rangeAnchor = anchor ?? current
            self.anchor = rangeAnchor
            if let anchorIdx = orderedIDs.firstIndex(of: rangeAnchor) {
                let low = min(anchorIdx, nextIdx)
                let high = max(anchorIdx, nextIdx)
                selected = Set(orderedIDs[low...high])
            } else {
                selected.insert(nextID)
            }
            focused = nextID
        } else {
            selected = [nextID]
            anchor = nextID
            focused = nextID
        }
        return true
    }
}

/// Platform-independent modifier flags for testing `FilesKeyCommand`.
public struct KeyModifiers: OptionSet, Equatable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)
}

/// Keyboard commands supported in the Files and Screenshots sections when focused.
public enum FilesKeyCommand: Equatable, Sendable {
    case selectAll
    case copy
    case copyPath
    case paste
    case open
    case revealInFinder
    case quickLook
    case removeFromShelf
    case moveToTrash
    case escape
    case navigate(NotchKey, extend: Bool)

    // Carbon virtual key codes
    private static let keyA = 0x00
    private static let keyC = 0x08
    private static let keyV = 0x09
    private static let keyR = 0x0F
    private static let keyO = 0x1F
    private static let keySpace = 0x31
    private static let keyDelete = 0x33
    private static let keyEscape = 0x35
    private static let keyForwardDelete = 0x75
    private static let keyLeft = 0x7B
    private static let keyRight = 0x7C
    private static let keyDown = 0x7D
    private static let keyUp = 0x7E

    public static func match(keyCode: Int, modifiers: KeyModifiers) -> FilesKeyCommand? {
        guard !modifiers.contains(.control) else { return nil }
        let cmd = modifiers.contains(.command)
        let opt = modifiers.contains(.option)
        let shift = modifiers.contains(.shift)

        switch keyCode {
        case keyA where cmd && !opt && !shift:
            return .selectAll
        case keyC where cmd && !opt && !shift:
            return .copy
        case keyC where cmd && opt && !shift:
            return .copyPath
        case keyV where cmd && !opt && !shift:
            return .paste
        case keyO where cmd && !opt && !shift:
            return .open
        case keyR where cmd && !opt && !shift:
            return .revealInFinder
        case keySpace where !cmd && !opt && !shift:
            return .quickLook
        case keyDelete where !cmd && !opt && !shift,
             keyForwardDelete where !cmd && !opt && !shift:
            return .removeFromShelf
        case keyDelete where cmd && !opt && !shift,
             keyForwardDelete where cmd && !opt && !shift:
            return .moveToTrash
        case keyEscape where !cmd && !opt && !shift:
            return .escape
        case keyLeft where !cmd && !opt:
            return .navigate(.left, extend: shift)
        case keyRight where !cmd && !opt:
            return .navigate(.right, extend: shift)
        case keyUp where !cmd && !opt:
            return .navigate(.up, extend: shift)
        case keyDown where !cmd && !opt:
            return .navigate(.down, extend: shift)
        default:
            return nil
        }
    }
}
