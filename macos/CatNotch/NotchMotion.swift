import SwiftUI

/// Shared motion tokens and Reduce-Motion-aware curves for CatNotch.
enum NotchMotion {
    static let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8)
    static let closeSpring = Animation.spring(response: 0.30, dampingFraction: 1.0)
    static let pageSpring = openSpring
    static let swapSpring = Animation.spring(response: 0.25, dampingFraction: 0.82)
    static let paneSwap = Animation.smooth(duration: 0.22)
    static let micro = Animation.easeOut(duration: 0.14)
    static let press = Animation.easeOut(duration: 0.10)
    static let list = Animation.easeOut(duration: 0.18)

    static func open(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.18) : openSpring
    }

    static func close(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.14) : closeSpring
    }

    static func page(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.15) : pageSpring
    }

    static func swap(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.14) : paneSwap
    }

    static func micro(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : micro
    }

    static func list(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : list
    }

    static func springList(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.14) : .spring(duration: 0.28)
    }
}

/// Visual feedback tier so icon buttons, text pills, and multi-line cards respond appropriately.
enum TactileTier {
    case icon
    case pill
    case card
}

/// Replaces single-size `LivelyButtonStyle` overuse with tiered hover, immediate press feedback, and Reduce Motion support.
struct TactileButtonStyle: ButtonStyle {
    var tier: TactileTier = .pill
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, tier: tier, destructive: destructive)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let tier: TactileTier
        let destructive: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var activeHover: Bool { hovering && enabled }
        private var activePress: Bool { configuration.isPressed && enabled }

        private var hoverBrightness: Double {
            guard activeHover else { return 0 }
            switch tier {
            case .icon: return 0.14
            case .pill: return 0.08
            case .card: return 0.06
            }
        }

        private var hoverScale: CGFloat {
            guard activeHover, !reduceMotion else { return 1 }
            switch tier {
            case .icon: return destructive ? 1.04 : 1.06
            case .pill: return 1.02
            case .card: return 1.0
            }
        }

        private var pressScale: CGFloat {
            guard !reduceMotion else { return 1 }
            switch tier {
            case .icon: return destructive ? 0.90 : 0.92
            case .pill: return 0.96
            case .card: return 0.985
            }
        }

        private var pressOpacity: Double {
            switch tier {
            case .icon: return destructive ? 0.74 : 0.78
            case .pill: return 0.80
            case .card: return 0.82
            }
        }

        private var hoverAnimation: Animation {
            if reduceMotion || destructive || tier != .icon {
                return NotchMotion.micro(reduceMotion: reduceMotion)
            }
            return .spring(duration: 0.18, bounce: 0.18)
        }

        var body: some View {
            configuration.label
                .brightness(hoverBrightness)
                .scaleEffect(activePress ? pressScale : hoverScale)
                .opacity(activePress ? pressOpacity : 1)
                .animation(hoverAnimation, value: activeHover)
                .animation(NotchMotion.press, value: activePress)
                .onHover { hovering = $0 }
                .pointerCursor()
        }
    }
}

extension ButtonStyle where Self == TactileButtonStyle {
    static func tactile(_ tier: TactileTier, destructive: Bool = false) -> TactileButtonStyle {
        TactileButtonStyle(tier: tier, destructive: destructive)
    }
}

/// Clickable list row and option card style: smooth background highlight on hover, immediate press dip, pointer cursor.
struct InteractiveRowButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 8
    var baseOpacity: Double = 0
    var hoverOpacity: Double = 0.08
    var tint: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, cornerRadius: cornerRadius, baseOpacity: baseOpacity, hoverOpacity: hoverOpacity, tint: tint)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let baseOpacity: Double
        let hoverOpacity: Double
        let tint: Color
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var activeHover: Bool { hovering && enabled }
        private var activePress: Bool { configuration.isPressed && enabled }

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint.opacity(activeHover ? hoverOpacity : baseOpacity))
                )
                .scaleEffect(activePress && !reduceMotion ? 0.985 : 1)
                .opacity(activePress ? 0.78 : 1)
                .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: activeHover)
                .animation(NotchMotion.press, value: activePress)
                .onHover { hovering = $0 }
                .pointerCursor()
        }
    }
}

extension ButtonStyle where Self == InteractiveRowButtonStyle {
    static var interactiveRow: InteractiveRowButtonStyle { InteractiveRowButtonStyle() }
    static func interactiveRow(cornerRadius: CGFloat = 8, baseOpacity: Double = 0, hoverOpacity: Double = 0.08, tint: Color = .white) -> InteractiveRowButtonStyle {
        InteractiveRowButtonStyle(cornerRadius: cornerRadius, baseOpacity: baseOpacity, hoverOpacity: hoverOpacity, tint: tint)
    }
}

/// Compact circular day-cell feedback for Calendar grids: subtle fill on hover without distorting small digits.
struct CalendarDayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration)
    }

    private struct BodyView: View {
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var activeHover: Bool { hovering && enabled }
        private var activePress: Bool { configuration.isPressed && enabled }

        var body: some View {
            configuration.label
                .background(Circle().fill(.white.opacity(activeHover ? 0.12 : 0)))
                .scaleEffect(activePress && !reduceMotion ? 0.93 : 1)
                .opacity(activePress ? 0.78 : 1)
                .animation(.easeOut(duration: 0.12), value: activeHover)
                .animation(NotchMotion.press, value: activePress)
                .onHover { hovering = $0 }
                .pointerCursor()
        }
    }
}

extension ButtonStyle where Self == CalendarDayButtonStyle {
    static var calendarDay: CalendarDayButtonStyle { CalendarDayButtonStyle() }
}

extension View {
    /// Consistent keyboard focus ring for text inputs inside the non-activating NotchPanel.
    func notchFocusBorder(focused: Bool, accent: Color, cornerRadius: CGFloat = 10) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(focused ? accent.opacity(0.6) : .white.opacity(0.12), lineWidth: focused ? 1.5 : 1)
        )
        .animation(NotchMotion.micro, value: focused)
    }
}
