import Testing
import Foundation
@testable import CatNotchCore

private let pages: [NotchPage] = [.home, .desk, .calendar, .files]
private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
private func day(_ d: Int, month: Int = 11) -> Date { cal.date(from: DateComponents(year: 2026, month: month, day: d))! }

@Suite(.tags(.unit, .keyboardFocus))
struct NotchKeysUnitTests {

@Test func escapeAlwaysCloses() {
    for page in NotchPage.allCases {
        #expect(NotchKeys.action(for: .escape, option: false, page: page) == .close)
    }
}

@Test func arrowsSwitchSectionsOffTheCalendar() {
    #expect(NotchKeys.action(for: .left, option: false, page: .home) == .section(-1))
    #expect(NotchKeys.action(for: .right, option: false, page: .files) == .section(1))
    #expect(NotchKeys.action(for: .up, option: false, page: .home) == nil)
}

@Test func landingOnTheCalendarKeepsArrowsOnSections() {
    #expect(NotchKeys.action(for: .left, option: false, page: .calendar) == .section(-1))
    #expect(NotchKeys.action(for: .right, option: false, page: .calendar) == .section(1))
    #expect(NotchKeys.action(for: .up, option: false, page: .calendar) == nil)
}

@Test func downChoosesADayOnTheCalendarOnly() {
    #expect(NotchKeys.action(for: .down, option: false, page: .calendar) == .day(.down))
    #expect(NotchKeys.action(for: .down, option: false, page: .home) == nil)
}

@Test func aChosenDayTakesTheArrowsButOptionStillSwitches() {
    #expect(NotchKeys.action(for: .left, option: false, page: .calendar, daySelected: true) == .day(.left))
    #expect(NotchKeys.action(for: .up, option: false, page: .calendar, daySelected: true) == .day(.up))
    #expect(NotchKeys.action(for: .left, option: true, page: .calendar, daySelected: true) == .section(-1))
    #expect(NotchKeys.action(for: .right, option: true, page: .calendar, daySelected: true) == .section(1))
}

@Test func sectionsStopAtTheEnds() {
    #expect(NotchKeys.page(from: .home, step: -1, among: pages) == .home)
    #expect(NotchKeys.page(from: .files, step: 1, among: pages) == .files)
    #expect(NotchKeys.page(from: .desk, step: 1, among: pages) == .calendar)
    #expect(NotchKeys.page(from: .desk, step: -1, among: pages) == .home)
}

@Test func aHiddenPageIsSkipped() {
    let noCalendar: [NotchPage] = [.home, .desk, .files]
    #expect(NotchKeys.page(from: .desk, step: 1, among: noCalendar) == .files)
    // a page not in the list (Calendar was just hidden) lands on the first
    #expect(NotchKeys.page(from: .calendar, step: 1, among: noCalendar) == .home)
}

@Test func daysMoveByOneAndByAWeek() {
    #expect(NotchKeys.day(from: day(10), key: .right, now: day(1), calendar: cal) == day(11))
    #expect(NotchKeys.day(from: day(10), key: .left, now: day(1), calendar: cal) == day(9))
    #expect(NotchKeys.day(from: day(10), key: .down, now: day(1), calendar: cal) == day(17))
    #expect(NotchKeys.day(from: day(10), key: .up, now: day(1), calendar: cal) == day(3))
}

@Test func daysCrossMonths() {
    #expect(NotchKeys.day(from: day(30), key: .right, now: day(1), calendar: cal) == day(1, month: 12))
    #expect(NotchKeys.day(from: day(1), key: .left, now: day(1), calendar: cal) == day(31, month: 10))
}

@Test func firstPressStartsFromToday() {
    let now = cal.date(byAdding: .hour, value: 15, to: day(5))!
    #expect(NotchKeys.day(from: nil, key: .right, now: now, calendar: cal) == day(5))
}

@Test func escapeCancelsActiveInteractionBeforeClosing() {
    #expect(NotchKeys.escapeAction(draggingTile: true, typing: true, peeking: true) == .cancelTileDrag)
    #expect(NotchKeys.escapeAction(draggingTile: false, typing: true, peeking: true) == .blurTextField)
    #expect(NotchKeys.escapeAction(draggingTile: false, typing: false, peeking: true) == .dismissPeek)
    #expect(NotchKeys.escapeAction(draggingTile: false, typing: false, peeking: false) == .closeNotch)
}

@Test func pageHandlesEmptyListAndZeroStep() {
    #expect(NotchKeys.page(from: .calendar, step: 1, among: []) == .calendar)
    #expect(NotchKeys.page(from: .calendar, step: -1, among: []) == .calendar)
    #expect(NotchKeys.page(from: .desk, step: 0, among: pages) == .desk)
    #expect(NotchKeys.page(from: .claude, step: 0, among: pages) == .home)
}

@Test func toggleShortcutIgnoresFullscreenHiddenPanel() {
    // Spec 0038 hides with alphaValue == 0 while keeping isVisible == true.
    #expect(NotchKeys.canToggle(visible: true, alpha: 1) == true)
    #expect(NotchKeys.canToggle(visible: true, alpha: 0.5) == true)
    #expect(NotchKeys.canToggle(visible: true, alpha: 0) == false)
    #expect(NotchKeys.canToggle(visible: true, alpha: -0.1) == false)
    #expect(NotchKeys.canToggle(visible: false, alpha: 1) == false)
    #expect(NotchKeys.canToggle(visible: false, alpha: 0) == false)
}

@Test func dragEscapeKeyRequiresVisibleShownPanelAndActiveDrag() {
    #expect(NotchKeys.holdsDragEscapeKey(visible: true, alpha: 1, draggingTile: true) == true)
    #expect(NotchKeys.holdsDragEscapeKey(visible: true, alpha: 0.5, draggingTile: true) == true)
    #expect(NotchKeys.holdsDragEscapeKey(visible: true, alpha: 0, draggingTile: true) == false)
    #expect(NotchKeys.holdsDragEscapeKey(visible: true, alpha: -0.1, draggingTile: true) == false)
    #expect(NotchKeys.holdsDragEscapeKey(visible: false, alpha: 1, draggingTile: true) == false)
    #expect(NotchKeys.holdsDragEscapeKey(visible: true, alpha: 1, draggingTile: false) == false)
}
}
