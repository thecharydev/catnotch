import Testing
import CoreGraphics
@testable import CatNotchCore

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
        configuredWidth: 380
    )
    #expect(balanced == CGSize(width: 380, height: 28))
}

@Test func externalBarSizeClampsWidthAndMenuBarHeight() {
    // Configured width clamped to 350...420.
    let tooNarrow = NotchSize.externalBarSize(screenWidth: 2560, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 280)
    #expect(tooNarrow.width == 350)
    let tooWide = NotchSize.externalBarSize(screenWidth: 2560, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 500)
    #expect(tooWide.width == 420)

    // Narrow screen clamps width to floor(screenWidth * 0.34), never below 240.
    let scaled = NotchSize.externalBarSize(screenWidth: 1000, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 420)
    #expect(scaled.width == 340)
    let tiny = NotchSize.externalBarSize(screenWidth: 600, menuBarHeight: 24, layout: .balancedGlance, configuredWidth: 380)
    #expect(tiny.width == 240)

    // Menu bar clearance height clamped to 26...32.
    let shortMenu = NotchSize.externalBarSize(screenWidth: 1920, menuBarHeight: 18, layout: .balancedGlance, configuredWidth: 380)
    #expect(shortMenu.height == 26)
    let tallMenu = NotchSize.externalBarSize(screenWidth: 1920, menuBarHeight: 34, layout: .balancedGlance, configuredWidth: 380)
    #expect(tallMenu.height == 32)
}

@Test func closedWithWingsExternalOverloadPreservesMacBookAndSizesExternal() {
    let macbook = NotchSize.closedWithWings(
        screenWidth: 1512,
        safeTop: 32,
        leftWidth: 660,
        rightWidth: 660,
        externalLayout: .balancedGlance,
        externalWidth: 380,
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
        externalWidth: 400,
        menuBarHeight: 25
    )
    #expect(external.cutout == 0)
    #expect(external.size == CGSize(width: 400, height: 29))
}
