import CoreGraphics
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .notchLifecycle))
struct NotchLayoutUnitTests {

@Test func homeIsAsWideAsItsTilesAndNeverUnder320() {
    let wide = NotchLayout.homeContent(tiles: [236, 328, 192])
    #expect(wide.width == 236 + 328 + 192 + 2 * NotchLayout.gap)
    #expect(wide.height == NotchLayout.tile)
    #expect(NotchLayout.homeContent(tiles: [236]).width + 2 * NotchLayout.side == NotchLayout.homeMinWidth)
}

@Test func openAddsPaddingAroundContent() {
    let open = NotchLayout.open(content: NotchLayout.deskContent, closedHeight: 30)
    #expect(open == CGSize(width: 720, height: 30 + 6 + 136 + 12))
}

@Test func calendarFollowsTheWeeks() {
    #expect(NotchLayout.calendarContent(weeks: 6).height - NotchLayout.calendarContent(weeks: 5).height == 22)
    #expect(NotchLayout.calendarContent(weeks: 5).width + 2 * NotchLayout.side == 580)
}

@Test func aRequestStripSitsAboveThePageAndWidensItToAtLeast420() {
    let page = NotchLayout.homeContent(tiles: [236])
    let with = NotchLayout.withStrip(page, strip: NotchLayout.claudePermission)
    #expect(with.width == NotchLayout.claudeWidth)
    #expect(with.height == page.height + NotchLayout.gap + NotchLayout.claudePermission)
    #expect(NotchLayout.withStrip(NotchLayout.deskContent, strip: 60).width == NotchLayout.deskContent.width)
}

@Test func aClosedNotchOpensToTheStripAlone() {
    #expect(NotchLayout.withStrip(nil, strip: NotchLayout.claudeQuestion) == CGSize(width: NotchLayout.claudeWidth, height: NotchLayout.claudeQuestion))
}

@Test func aSmallQuestionCardHugsItsContentAndALongOneStaysUnderTheMax() {
    func question(_ text: String, options: Int, description: String = "") -> ClaudeQuestion {
        .init(question: text, header: "", multiSelect: true, options: (0..<options).map { .init(label: "Option \($0)", description: description) })
    }
    let small = NotchLayout.claudeCard([question("Pick one?", options: 2)])
    #expect(small < 220)
    #expect(NotchLayout.claudeCard([question("Pick one?", options: 2), question("Which?", options: 4, description: String(repeating: "x", count: 300))]) > small)
    let long = NotchLayout.claudeCard([question(String(repeating: "word ", count: 200), options: 12, description: String(repeating: "x", count: 300))])
    #expect(long > 280)
    #expect(long <= NotchLayout.claudeCardMax)
}

@Test func homeGrowsByTheNextEventLine() {
    let plain = NotchLayout.homeContent(tiles: [236])
    #expect(NotchLayout.homeContent(tiles: [236], nextEvent: true).height - plain.height == NotchLayout.nextEventLine)
}

@Test func showAllScreenshotsIsAsWideAsFilesAndTallerForARowOrTwoMore() {
    #expect(NotchLayout.screenshotsContent.width == NotchLayout.filesContent.width)
    #expect(NotchLayout.screenshotsContent.height >= NotchLayout.filesContent.height + 100)
}

@Test func resizeCurveUsesCloseSpringWhenStripLeavesOrFoldsAndNilWhenClosed() {
    #expect(NotchLayout.resizeCurve(isOpen: false, page: .home, previousPage: .home, stripHeight: nil, previousStripHeight: 96) == nil)
    #expect(NotchLayout.resizeCurve(isOpen: true, page: .home, previousPage: .home, stripHeight: nil, previousStripHeight: 96) == .close)
    #expect(NotchLayout.resizeCurve(isOpen: true, page: .home, previousPage: .home, stripHeight: 96, previousStripHeight: 178) == .close)
    #expect(NotchLayout.resizeCurve(isOpen: true, page: .home, previousPage: .home, stripHeight: 96, previousStripHeight: nil) == .open)
    #expect(NotchLayout.resizeCurve(isOpen: true, page: .home, previousPage: .calendar, stripHeight: nil, previousStripHeight: 96) == .open)
}

@Test func pageTransitionUnfoldsWhenOpeningAndIsNilWhenClosed() {
    #expect(NotchLayout.pageTransition(isOpen: false, wasOpen: false, from: .home, to: .home) == nil)
    #expect(NotchLayout.pageTransition(isOpen: false, wasOpen: true, from: .home, to: .calendar) == nil)
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: false, from: .home, to: .home) == .unfold)
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: false, from: .home, to: .home, reduceMotion: true) == .crossfade)
}

@Test func pageTransitionSlidesAlongDockOrderWhileOpenAndCrossfadesForReduceMotion() {
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .home, to: .home) == nil)
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .home, to: .desk) == .slide(.forward))
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .home, to: .claude) == .slide(.forward))
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .calendar, to: .files) == .slide(.forward))
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .claude, to: .home) == .slide(.backward))
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .files, to: .calendar) == .slide(.backward))
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .home, to: .desk, reduceMotion: true) == .crossfade)
    #expect(NotchLayout.pageTransition(isOpen: true, wasOpen: true, from: .desk, to: .home, reduceMotion: true) == .crossfade)
}

@Test func claudeSessionsCapsAtFiveVisibleRows() {
    #expect(NotchLayout.claudeRowsMax == 5)
    let empty = NotchLayout.claudeSessionsContent(count: 0)
    let five = NotchLayout.claudeSessionsContent(count: 5)
    let many = NotchLayout.claudeSessionsContent(count: 12)
    #expect(empty.height == NotchLayout.claudeHeading + NotchLayout.claudeRow)
    #expect(five.height == NotchLayout.claudeHeading + 5 * NotchLayout.claudeRow)
    #expect(many == five)
}

@Test func emptyClaudeCardReturnsChromeHeight() {
    #expect(NotchLayout.claudeCard([]) == 118)
}
}
