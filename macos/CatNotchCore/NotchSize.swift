import CoreGraphics

public enum NotchSize {
    /// The closed Notch on a Mac with no hardware notch (the Electron Notch's 240 by 30).
    public static let fallback = CGSize(width: 240, height: 30)

    /// Allowed width range for the Balanced Glance bar on external displays (centered around `defaultExternalWidth`).
    public static let externalWidthRange: ClosedRange<CGFloat> = 200...280
    /// Default width for the Balanced Glance bar on external displays, matching the Mac notch ratio.
    public static let defaultExternalWidth: CGFloat = 240

    /// The closed Notch size on an external display without a hardware cutout.
    public static func externalBarSize(
        screenWidth: CGFloat,
        menuBarHeight: CGFloat,
        layout: ExternalBarLayout,
        configuredWidth: CGFloat
    ) -> CGSize {
        switch layout {
        case .compactPill:
            return fallback
        case .balancedGlance:
            let clampedConfig = min(externalWidthRange.upperBound, max(externalWidthRange.lowerBound, configuredWidth))
            let maxAvailable = max(externalWidthRange.lowerBound, floor(screenWidth * 0.34))
            let width = min(clampedConfig, maxAvailable)
            let height = min(32, max(24, menuBarHeight))
            return CGSize(width: width, height: height)
        }
    }

    /// The hardware notch's size on a notched screen (the gap between the two top areas, as tall as the
    /// top safe area), else the fallback. Inputs are the NSScreen values; nil sides mean no notch.
    public static func closed(screenWidth: CGFloat, safeTop: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?) -> CGSize {
        guard safeTop > 0, let leftWidth, let rightWidth else { return fallback }
        return CGSize(width: screenWidth - leftWidth - rightWidth, height: safeTop)
    }

    /// Room either side of a hardware notch for the clock.
    public static let wing: CGFloat = 64

    /// Room either side of a hardware notch for the companion alone.
    public static let idleWing: CGFloat = 30

    /// How wide each wing is, fitted to the widest thing either side shows (`content`, 0 when nothing shows): the edge
    /// inset and a small gap round it, never under `idleWing` or over the Electron Notch's full `wing`.
    public static func wing(content: CGFloat) -> CGFloat {
        content > 0 ? min(wing, max(idleWing, NotchLayout.closedInset + content + 6)) : 0
    }

    /// The closed Notch as drawn. With a hardware notch it is the cutout plus a wing each side (so it stays centred
    /// on the cutout) and `cutout` is the cutout's width, which stays black. Without one it is the default size and `cutout` is 0.
    public static func closedWithWings(screenWidth: CGFloat, safeTop: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?) -> (size: CGSize, cutout: CGFloat) {
        guard safeTop > 0, leftWidth != nil, rightWidth != nil else { return (fallback, 0) }
        let hardware = closed(screenWidth: screenWidth, safeTop: safeTop, leftWidth: leftWidth, rightWidth: rightWidth)
        return (CGSize(width: hardware.width + 2 * wing, height: hardware.height), hardware.width)
    }

    /// The closed Notch as drawn, supporting Balanced Glance or Compact Pill on external displays without a cutout.
    public static func closedWithWings(
        screenWidth: CGFloat,
        safeTop: CGFloat,
        leftWidth: CGFloat?,
        rightWidth: CGFloat?,
        externalLayout: ExternalBarLayout,
        externalWidth: CGFloat,
        menuBarHeight: CGFloat
    ) -> (size: CGSize, cutout: CGFloat) {
        if safeTop > 0, leftWidth != nil, rightWidth != nil {
            return closedWithWings(screenWidth: screenWidth, safeTop: safeTop, leftWidth: leftWidth, rightWidth: rightWidth)
        }
        let external = externalBarSize(
            screenWidth: screenWidth,
            menuBarHeight: menuBarHeight,
            layout: externalLayout,
            configuredWidth: externalWidth
        )
        return (external, 0)
    }
}
