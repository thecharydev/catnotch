import CoreGraphics
import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .companionAppearance))
struct NotchPagesUnitTests {

@Test func pageOrderDefaultsAndRoundTrips() throws {
    var data = StoreData()
    #expect(data.pageOrder == [.desk, .calendar, .reminders, .files, .claude])

    data.pageOrder = [.claude, .files, .desk, .reminders, .calendar]
    let encoded = try JSONEncoder().encode(data)
    let decoded = try JSONDecoder().decode(StoreData.self, from: encoded)
    #expect(decoded.pageOrder == [.claude, .files, .desk, .reminders, .calendar])
}

@Test func pageOrderNormalizesHomeDuplicatesUnknownAndMissing() {
    var data = StoreData()
    data.settings["pageOrder"] = .array([.string("home"), .string("bogus"), .string("claude"), .string("claude"), .number(99), .string("files")])
    #expect(data.pageOrder == [.claude, .files, .desk, .calendar, .reminders])

    data.settings["pageOrder"] = .string("not-an-array")
    #expect(data.pageOrder == [.desk, .calendar, .reminders, .files, .claude])
}

@Test func shownPagesFollowCustomOrderWithHomePinnedFirst() {
    let order: [NotchPage] = [.claude, .files, .calendar, .reminders, .desk]
    #expect(NotchPage.shown(calendar: true, off: [], order: order) == [.home, .claude, .files, .calendar, .reminders, .desk])
    #expect(NotchPage.shown(calendar: false, off: [.reminders], order: order) == [.home, .claude, .files, .desk])
}

@Test func moveReordersVisiblePagesAndPreservesHiddenSlots() {
    // calendar and reminders are hidden; visible reorderable pages are [desk, files, claude]
    let visible: Set<NotchPage> = [.desk, .files, .claude]
    let moved = NotchPageOrder.move([.desk, .calendar, .reminders, .files, .claude], page: .claude, toVisibleIndex: 0, visible: visible)
    #expect(moved == [.claude, .calendar, .reminders, .desk, .files])
    #expect(NotchPageOrder.shown(calendar: false, off: [.reminders], order: moved) == [.home, .claude, .desk, .files])
}

@Test func reorderMovesPageToTargetSlot() {
    let initial: [NotchPage] = [.desk, .calendar, .reminders, .files, .claude]
    let reordered = NotchPageOrder.reorder(initial, moving: .claude, to: .calendar)
    #expect(reordered == [.desk, .claude, .calendar, .reminders, .files])
}

@Test func tabDragClampsAndSwapsSymmetrically() {
    // 3 tabs, width 24, gap 3 -> pitch 27
    let left = NotchPageDrag.step(count: 3, startIndex: 0, translation: -20, tabWidth: 24, gap: 3)
    #expect(left.targetIndex == 0)
    #expect(left.offset == 0)

    // Dragging tab 0 right by 30pt: draggedMinX = 30, center = 42. Next tab center = 27 + 12 = 39 -> swaps to index 1.
    let swap1 = NotchPageDrag.step(count: 3, startIndex: 0, translation: 30, tabWidth: 24, gap: 3)
    #expect(swap1.targetIndex == 1)

    // Clamped right: max minX = 2 * 27 = 54
    let right = NotchPageDrag.step(count: 3, startIndex: 0, translation: 200, tabWidth: 24, gap: 3)
    #expect(right.targetIndex == 2)
    #expect(right.offset == 0)
}
}
