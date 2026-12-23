import CoreGraphics
import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .companionAppearance))
struct HomeTilesUnitTests {

@Test func homeOrderDefaultsAndRoundTrips() throws {
    var data = StoreData()
    #expect(data.homeOrder == [.companion, .tasks, .music, .usage])

    data.homeOrder = [.usage, .companion, .tasks, .music]
    let encoded = try JSONEncoder().encode(data)
    let decoded = try JSONDecoder().decode(StoreData.self, from: encoded)
    #expect(decoded.homeOrder == [.usage, .companion, .tasks, .music])
}

@Test func homeOrderNormalizesUnknownDuplicatesAndMissing() {
    var data = StoreData()
    data.settings["homeOrder"] = .array([.string("bogus"), .string("usage"), .string("usage"), .number(42)])
    #expect(data.homeOrder == [.usage, .companion, .tasks, .music])

    data.settings["homeOrder"] = .string("not-an-array")
    #expect(data.homeOrder == [.companion, .tasks, .music, .usage])
}

@Test func moveReordersVisibleTilesAndPreservesHiddenSlots() {
    // music is hidden; visible tiles are [companion, usage] at slots 0 and 2
    let visible: Set<HomeTile> = [.companion, .usage]
    let moved = HomeTileOrder.move([.companion, .tasks, .music, .usage], tile: .usage, toVisibleIndex: 0, visible: visible)
    #expect(moved == [.usage, .tasks, .music, .companion])
    #expect(HomeTileOrder.visible(in: moved, visible: visible) == [.usage, .companion])
    // When music and tasks become visible, they stay in their middle slots
    #expect(HomeTileOrder.visible(in: moved, visible: [.companion, .tasks, .music, .usage]) == [.usage, .tasks, .music, .companion])

    // music is first and hidden; moving companion after usage keeps music first
    let moved2 = HomeTileOrder.move([.music, .companion, .tasks, .usage], tile: .companion, toVisibleIndex: 1, visible: visible)
    #expect(moved2 == [.music, .usage, .tasks, .companion])
}

@Test func dragClampsToRowAndSwapsAcrossMidpointsWithoutOscillation() {
    let tiles: [(HomeTile, CGFloat)] = [(.companion, 236), (.music, 328), (.usage, 192)]
    // Dragging companion (index 0)
    // Clamped left: cannot go below 0
    let left = HomeTileDrag.step(tiles: tiles, dragging: .companion, startMinX: 0, translation: -50, gap: 10)
    #expect(left.targetIndex == 0)
    #expect(left.offset == 0)

    // Music center is at 236 + 10 + 164 = 410; companion center is draggedMinX + 118.
    // At translation 293, companion center = 293 + 118 = 411 > 410 -> swaps to index 1.
    let swap1 = HomeTileDrag.step(tiles: tiles, dragging: .companion, startMinX: 0, translation: 293, gap: 10)
    #expect(swap1.targetIndex == 1)

    // After swapping, tiles are [music(328), companion(236), usage(192)]; companion baseMinX is 338.
    // At the same translation 293, it must NOT oscillate back to 0.
    let afterSwap1: [(HomeTile, CGFloat)] = [(.music, 328), (.companion, 236), (.usage, 192)]
    let stable = HomeTileDrag.step(tiles: afterSwap1, dragging: .companion, startMinX: 0, translation: 293, gap: 10)
    #expect(stable.targetIndex == 1)

    // Clamped right: total width = 236 + 10 + 328 + 10 + 192 = 776; max minX for companion = 776 - 236 = 540.
    let right = HomeTileDrag.step(tiles: afterSwap1, dragging: .companion, startMinX: 0, translation: 900, gap: 10)
    #expect(right.targetIndex == 2)
    // At index 2, companion baseMinX is 328 + 10 + 192 + 10 = 540, so offset is 0.
    #expect(right.offset == 0)
}

@Test func visibleSetFollowsAvatarTasksMusicAndUsageFlags() {
    #expect(HomeTileOrder.visibleSet(showAvatar: true, deskEnabled: true, hasTasks: false, showMusic: true, hasTrack: false, usageAvailable: false) == [.companion])
    #expect(HomeTileOrder.visibleSet(showAvatar: true, deskEnabled: true, hasTasks: true, showMusic: true, hasTrack: true, usageAvailable: true) == [.companion, .tasks, .music, .usage])
    #expect(HomeTileOrder.visibleSet(showAvatar: true, deskEnabled: false, hasTasks: true, showMusic: false, hasTrack: true, usageAvailable: false) == [.companion])
    #expect(HomeTileOrder.visibleSet(showAvatar: false, deskEnabled: true, hasTasks: false, showMusic: false, hasTrack: true, usageAvailable: false).isEmpty)
}

@Test func dragStepWithEmptyTilesAndMoveWithOutOfBoundsIndex() {
    let step = HomeTileDrag.step(tiles: [], dragging: .companion, startMinX: 0, translation: 120, gap: 10)
    #expect(step == HomeTileDrag.Step(targetIndex: 0, offset: 0))

    let visible: Set<HomeTile> = [.companion, .music, .usage]
    let clampedHigh = HomeTileOrder.move([.companion, .tasks, .music, .usage], tile: .companion, toVisibleIndex: 99, visible: visible)
    #expect(clampedHigh == [.music, .tasks, .usage, .companion])

    let clampedLow = HomeTileOrder.move([.companion, .tasks, .music, .usage], tile: .usage, toVisibleIndex: -5, visible: visible)
    #expect(clampedLow == [.usage, .tasks, .companion, .music])
}
}
