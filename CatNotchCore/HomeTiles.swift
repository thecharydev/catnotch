import CoreGraphics
import Foundation

/// A reorderable Home tile in the open Notch's Home row.
public enum HomeTile: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case companion
    case tasks
    case music
    case usage

    public static let defaultOrder: [HomeTile] = [.companion, .tasks, .music, .usage]
}

public enum HomeTileOrder {
    /// Normalizes a saved tile order: keeps valid tiles in order, drops duplicates, and appends missing defaults.
    public static func normalize(_ raw: [HomeTile]) -> [HomeTile] {
        var seen = Set<HomeTile>()
        var result: [HomeTile] = []
        for tile in raw where seen.insert(tile).inserted {
            result.append(tile)
        }
        for tile in HomeTile.defaultOrder where seen.insert(tile).inserted {
            result.append(tile)
        }
        return result
    }

    /// Which Home tiles should be shown given the current visibility settings.
    public static func visibleSet(showAvatar: Bool, deskEnabled: Bool, hasTasks: Bool, showMusic: Bool, hasTrack: Bool, usageAvailable: Bool) -> Set<HomeTile> {
        var set = Set<HomeTile>()
        if showAvatar { set.insert(.companion) }
        if deskEnabled && hasTasks { set.insert(.tasks) }
        if showMusic && hasTrack { set.insert(.music) }
        if usageAvailable { set.insert(.usage) }
        return set
    }

    /// Visible tiles in their saved order.
    public static func visible(in order: [HomeTile], visible: Set<HomeTile>) -> [HomeTile] {
        normalize(order).filter { visible.contains($0) }
    }

    /// Moves `tile` to `toVisibleIndex` among currently `visible` tiles, keeping hidden tiles in their slots.
    public static func move(_ order: [HomeTile], tile: HomeTile, toVisibleIndex targetIndex: Int, visible: Set<HomeTile>) -> [HomeTile] {
        var normalized = normalize(order)
        let slots = normalized.indices.filter { visible.contains(normalized[$0]) }
        var shown = slots.map { normalized[$0] }
        guard let from = shown.firstIndex(of: tile), !shown.isEmpty else { return normalized }
        let clamped = max(0, min(shown.count - 1, targetIndex))
        guard from != clamped else { return normalized }
        shown.remove(at: from)
        shown.insert(tile, at: clamped)
        for (slot, movedTile) in zip(slots, shown) {
            normalized[slot] = movedTile
        }
        return normalized
    }
}

public enum HomeTileDrag {
    public struct Step: Equatable, Sendable {
        public let targetIndex: Int
        public let offset: CGFloat

        public init(targetIndex: Int, offset: CGFloat) {
            self.targetIndex = targetIndex
            self.offset = offset
        }
    }

    public static func baseMinX(tiles: [(tile: HomeTile, width: CGFloat)], index: Int, gap: CGFloat) -> CGFloat {
        guard index > 0 else { return 0 }
        return tiles.prefix(index).reduce(0) { $0 + $1.width + gap }
    }

    /// Computes the live slot index and horizontal visual offset for a dragged tile, clamped to the row.
    public static func step(
        tiles: [(tile: HomeTile, width: CGFloat)],
        dragging: HomeTile,
        startMinX: CGFloat,
        translation: CGFloat,
        gap: CGFloat
    ) -> Step {
        guard tiles.count > 1, let startIndex = tiles.firstIndex(where: { $0.tile == dragging }) else {
            return Step(targetIndex: 0, offset: 0)
        }
        var working = tiles
        var index = startIndex
        let draggedWidth = working[index].width
        let totalWidth = working.reduce(0) { $0 + $1.width } + gap * CGFloat(working.count - 1)
        let draggedMinX = max(0, min(totalWidth - draggedWidth, startMinX + translation))
        let draggedCenterX = draggedMinX + draggedWidth / 2
        var currentBase = baseMinX(tiles: working, index: index, gap: gap)

        while index < working.count - 1 {
            let rightWidth = working[index + 1].width
            let swapThreshold = currentBase + (draggedWidth + gap + rightWidth) / 2
            guard draggedCenterX > swapThreshold else { break }
            working.swapAt(index, index + 1)
            currentBase += rightWidth + gap
            index += 1
        }

        while index > 0 {
            let leftWidth = working[index - 1].width
            let leftBase = currentBase - gap - leftWidth
            let swapThreshold = leftBase + (leftWidth + gap + draggedWidth) / 2
            guard draggedCenterX < swapThreshold else { break }
            working.swapAt(index, index - 1)
            currentBase = leftBase
            index -= 1
        }

        return Step(targetIndex: index, offset: draggedMinX - currentBase)
    }
}

public extension StoreData {
    var homeOrder: [HomeTile] {
        get {
            guard case .array(let items) = settings["homeOrder"] else { return HomeTile.defaultOrder }
            let parsed: [HomeTile] = items.compactMap {
                guard case .string(let s) = $0 else { return nil }
                return HomeTile(rawValue: s)
            }
            return HomeTileOrder.normalize(parsed)
        }
        set {
            let normalized = HomeTileOrder.normalize(newValue)
            settings["homeOrder"] = .array(normalized.map { .string($0.rawValue) })
        }
    }
}
