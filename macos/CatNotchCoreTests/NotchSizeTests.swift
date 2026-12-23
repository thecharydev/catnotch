import Testing
import CoreGraphics
@testable import CatNotchCore

@Suite(.tags(.unit, .notchLifecycle))
struct NotchSizeUnitTests {

@Test func notchedMacUsesHardwareSize() {
    // 1512pt wide screen, 32pt safe area, 660pt either side of the notch.
    let size = NotchSize.closed(screenWidth: 1512, safeTop: 32, leftWidth: 660, rightWidth: 660)
    #expect(size == CGSize(width: 192, height: 32))
}

@Test func macWithoutNotchUsesDefault() {
    #expect(NotchSize.closed(screenWidth: 1920, safeTop: 0, leftWidth: nil, rightWidth: nil) == NotchSize.fallback)
}

@Test func safeAreaWithoutSidesUsesDefault() {
    #expect(NotchSize.closed(screenWidth: 1920, safeTop: 32, leftWidth: nil, rightWidth: nil) == NotchSize.fallback)
}

@Test func notchedClosedGrowsWingsAroundTheCutout() {
    let bar = NotchSize.closedWithWings(screenWidth: 1512, safeTop: 32, leftWidth: 660, rightWidth: 660)
    #expect(bar.cutout == 192)
    #expect(bar.size == CGSize(width: 192 + 2 * NotchSize.wing, height: 32))
}

@Test func closedWithoutCutoutIsTheDefaultSize() {
    let bar = NotchSize.closedWithWings(screenWidth: 1920, safeTop: 0, leftWidth: nil, rightWidth: nil)
    #expect(bar.cutout == 0)
    #expect(bar.size == NotchSize.fallback)
}

@Test func wingsFollowWhatTheClosedNotchShows() {
    #expect(NotchSize.wing(content: 0) == 0) // just the cutout
    #expect(NotchSize.wing(content: 20) == NotchLayout.closedInset + 20 + 6) // the companion: hugs it
    #expect(NotchSize.wing(content: 4) == NotchSize.idleWing) // never tighter than the idle wing
    #expect(NotchSize.wing(content: 200) == NotchSize.wing) // never wider than the Electron wing
}

@Test func externalBarSizeSupportsBalancedGlanceAndCompactPill() {
    #expect(NotchLayout.closedInsetBalanced == 14)

    let pill = NotchSize.externalBarSize(
        screenWidth: 1920,
        menuBarHeight: 24,
        layout: .compactPill,
        configuredWidth: 400
    )
    #expect(pill == NotchSize.fallback)

    let balanced = NotchSize.externalBarSize(
        screenWidth: 1920,
        menuBarHeight: 24,
        layout: .balancedGlance,
        configuredWidth: 240
    )
    #expect(balanced == CGSize(width: 240, height: 24))
}

@Test func externalBarSizeClampsWidthAndMenuBarHeight() {
    // Configured width clamped to 200...280.
    let tooNarrow = NotchSize.externalBarSize(screenWidth: 2560, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 150)
    #expect(tooNarrow.width == 200)
    let tooWide = NotchSize.externalBarSize(screenWidth: 2560, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 500)
    #expect(tooWide.width == 280)

    // Narrow screen clamps width to floor(screenWidth * 0.34), never below 200.
    let scaled = NotchSize.externalBarSize(screenWidth: 700, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 280)
    #expect(scaled.width == 238)
    let tiny = NotchSize.externalBarSize(screenWidth: 500, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 240)
    #expect(tiny.width == 200)

    // Menu bar clearance height clamped to 24...32.
    let shortMenu = NotchSize.externalBarSize(screenWidth: 1920, menuBarHeight: 18, layout: .balancedGlance, configuredWidth: 240)
    #expect(shortMenu.height == 24)
    let tallMenu = NotchSize.externalBarSize(screenWidth: 1920, menuBarHeight: 34, layout: .balancedGlance, configuredWidth: 240)
    #expect(tallMenu.height == 32)
}

@Test func closedWithWingsExternalOverloadPreservesMacBookAndSizesExternal() {
    let macbook = NotchSize.closedWithWings(
        screenWidth: 1512,
        safeTop: 32,
        leftWidth: 660,
        rightWidth: 660,
        externalLayout: .balancedGlance,
        externalWidth: 240,
        menuBarHeight: 24
    )
    #expect(macbook.cutout == 192)
    #expect(macbook.size == CGSize(width: 192 + 2 * NotchSize.wing, height: 32))

    let external = NotchSize.closedWithWings(
        screenWidth: 2560,
        safeTop: 0,
        leftWidth: nil,
        rightWidth: nil,
        externalLayout: .balancedGlance,
        externalWidth: 260,
        menuBarHeight: 25
    )
    #expect(external.cutout == 0)
    #expect(external.size == CGSize(width: 260, height: 25))
}

@Test func externalBarSizeClampsZeroAndNegativeInputs() {
    let zero = NotchSize.externalBarSize(screenWidth: 0, menuBarHeight: 0, layout: .balancedGlance, configuredWidth: 0)
    #expect(zero == CGSize(width: 200, height: 24))

    let negative = NotchSize.externalBarSize(screenWidth: -800, menuBarHeight: -10, layout: .balancedGlance, configuredWidth: -50)
    #expect(negative == CGSize(width: 200, height: 24))
}

@Test func balancedInsetScalesWithBarWidth() {
    #expect(NotchLayout.balancedInset(for: 200) == 10)
    #expect(NotchLayout.balancedInset(for: 240) == 12)
    #expect(NotchLayout.balancedInset(for: 280) == 14)
}
}
