import CoreGraphics
import Foundation

public extension NotchPage {
    /// The 5 reorderable Notch pages in their default order. Home is always pinned first and is not included.
    static let reorderableDefaultOrder: [NotchPage] = [.desk, .calendar, .reminders, .files, .claude]
}

public enum NotchPageOrder {
    /// Normalizes a saved page order: keeps valid reorderable pages in order, drops `.home`, duplicates, and appends missing defaults.
    public static func normalize(_ raw: [NotchPage]) -> [NotchPage] {
        let allowed = Set(NotchPage.reorderableDefaultOrder)
        var seen = Set<NotchPage>()
        var result: [NotchPage] = []
        for page in raw where allowed.contains(page) && seen.insert(page).inserted {
            result.append(page)
        }
        for page in NotchPage.reorderableDefaultOrder where seen.insert(page).inserted {
            result.append(page)
        }
        return result
    }

    /// The sections the dock shows, in order: `.home` first, followed by enabled reorderable pages in `order`.
    public static func shown(calendar: Bool, off: Set<NotchPage> = [], order: [NotchPage] = NotchPage.reorderableDefaultOrder) -> [NotchPage] {
        [.home] + normalize(order).filter { ($0 != .calendar || calendar) && !off.contains($0) }
    }

    /// Moves `page` to `toVisibleIndex` among currently `visible` reorderable pages, keeping hidden pages in their slots.
    public static func move(_ order: [NotchPage], page: NotchPage, toVisibleIndex targetIndex: Int, visible: Set<NotchPage>) -> [NotchPage] {
        var normalized = normalize(order)
        let slots = normalized.indices.filter { visible.contains(normalized[$0]) }
        var shown = slots.map { normalized[$0] }
        guard let from = shown.firstIndex(of: page), !shown.isEmpty else { return normalized }
        let clamped = max(0, min(shown.count - 1, targetIndex))
        guard from != clamped else { return normalized }
        shown.remove(at: from)
        shown.insert(page, at: clamped)
        for (slot, movedPage) in zip(slots, shown) {
            normalized[slot] = movedPage
        }
        return normalized
    }

    /// Moves `page` to the slot of `target` in the full reorderable list (used by Settings drag-and-drop).
    public static func reorder(_ order: [NotchPage], moving page: NotchPage, to target: NotchPage) -> [NotchPage] {
        var normalized = normalize(order)
        guard page != target,
              let from = normalized.firstIndex(of: page),
              let to = normalized.firstIndex(of: target) else { return normalized }
        normalized.remove(at: from)
        normalized.insert(page, at: to)
        return normalized
    }
}

public enum NotchPageDrag {
    public struct Step: Equatable, Sendable {
        public let targetIndex: Int
        public let offset: CGFloat

        public init(targetIndex: Int, offset: CGFloat) {
            self.targetIndex = targetIndex
            self.offset = offset
        }
    }

    /// Computes the live slot index and horizontal visual offset for a dragged Notch tab, clamped to the reorderable tabs.
    public static func step(
        count: Int,
        startIndex: Int,
        translation: CGFloat,
        tabWidth: CGFloat,
        gap: CGFloat
    ) -> Step {
        guard count > 1, startIndex >= 0, startIndex < count else {
            return Step(targetIndex: 0, offset: 0)
        }
        let pitch = tabWidth + gap
        let startMinX = CGFloat(startIndex) * pitch
        let maxMinX = CGFloat(count - 1) * pitch
        let draggedMinX = max(0, min(maxMinX, startMinX + translation))
        let draggedCenterX = draggedMinX + tabWidth / 2

        var index = startIndex
        var currentBase = startMinX
        while index < count - 1 {
            let swapThreshold = currentBase + tabWidth + gap / 2
            guard draggedCenterX > swapThreshold else { break }
            currentBase += pitch
            index += 1
        }
        while index > 0 {
            let swapThreshold = currentBase - gap / 2
            guard draggedCenterX < swapThreshold else { break }
            currentBase -= pitch
            index -= 1
        }

        return Step(targetIndex: index, offset: draggedMinX - currentBase)
    }
}

public extension StoreData {
    var pageOrder: [NotchPage] {
        get {
            guard case .array(let items) = settings["pageOrder"] else { return NotchPage.reorderableDefaultOrder }
            let parsed: [NotchPage] = items.compactMap {
                guard case .string(let s) = $0 else { return nil }
                return NotchPage(rawValue: s)
            }
            return NotchPageOrder.normalize(parsed)
        }
        set {
            let normalized = NotchPageOrder.normalize(newValue)
            settings["pageOrder"] = .array(normalized.map { .string($0.rawValue) })
        }
    }
}
