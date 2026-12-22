import Foundation

/// A point-in-time snapshot of the focus timer's phase for Balanced Glance resolution.
public enum FocusPhaseSnapshot: Equatable, Sendable {
    case idle
    case running(secondsRemaining: Int, progress: Double)
    case paused(secondsRemaining: Int, progress: Double)
}

/// All inputs needed to resolve the collapsed Balanced Glance bar on an external display.
public struct BalancedGlanceInput: Equatable, Sendable {
    public var closedCompanion: Bool
    public var closedClock: Bool
    public var showMusic: Bool
    public var showCalendar: Bool
    public var filesEnabled: Bool
    public var pendingRequestsCount: Int
    public var pendingRequestTitle: String?
    public var headphonesName: String?
    public var workingAgentLabel: String?
    public var focusPhase: FocusPhaseSnapshot
    public var nowPlayingTitle: String?
    public var upcomingEventLabel: String?
    public var isDraggingFiles: Bool
    public var shelfCount: Int

    public init(
        closedCompanion: Bool = true,
        closedClock: Bool = true,
        showMusic: Bool = true,
        showCalendar: Bool = true,
        filesEnabled: Bool = true,
        pendingRequestsCount: Int = 0,
        pendingRequestTitle: String? = nil,
        headphonesName: String? = nil,
        workingAgentLabel: String? = nil,
        focusPhase: FocusPhaseSnapshot = .idle,
        nowPlayingTitle: String? = nil,
        upcomingEventLabel: String? = nil,
        isDraggingFiles: Bool = false,
        shelfCount: Int = 0
    ) {
        self.closedCompanion = closedCompanion
        self.closedClock = closedClock
        self.showMusic = showMusic
        self.showCalendar = showCalendar
        self.filesEnabled = filesEnabled
        self.pendingRequestsCount = pendingRequestsCount
        self.pendingRequestTitle = pendingRequestTitle
        self.headphonesName = headphonesName
        self.workingAgentLabel = workingAgentLabel
        self.focusPhase = focusPhase
        self.nowPlayingTitle = nowPlayingTitle
        self.upcomingEventLabel = upcomingEventLabel
        self.isDraggingFiles = isDraggingFiles
        self.shelfCount = shelfCount
    }
}

/// The primary contextual activity shown in the center zone of the Balanced Glance bar.
public enum BalancedGlanceCenter: Equatable, Sendable {
    case pendingRequest(title: String, count: Int)
    case headphones(name: String)
    case aiWorking(label: String)
    case focus(secondsRemaining: Int, progress: Double, paused: Bool)
    case music(title: String)
    case calendar(label: String)
    case fileDrop
    case shelf(count: Int)
    case idle
}

/// Up to one compact secondary indicator shown in the right zone when not already in the center.
public enum BalancedGlanceSecondary: Equatable, Sendable {
    case none
    case musicArt
    case focusCompact(secondsRemaining: Int, progress: Double, paused: Bool)
}

/// The resolved three-zone layout for the collapsed external-display Balanced Glance bar.
public struct BalancedGlanceLayout: Equatable, Sendable {
    public var showLeftCompanion: Bool
    public var showCompanionAlertDot: Bool
    public var center: BalancedGlanceCenter
    public var secondary: BalancedGlanceSecondary
    public var showRightClock: Bool
    public var centerClockFallback: Bool

    public init(
        showLeftCompanion: Bool,
        showCompanionAlertDot: Bool,
        center: BalancedGlanceCenter,
        secondary: BalancedGlanceSecondary,
        showRightClock: Bool,
        centerClockFallback: Bool
    ) {
        self.showLeftCompanion = showLeftCompanion
        self.showCompanionAlertDot = showCompanionAlertDot
        self.center = center
        self.secondary = secondary
        self.showRightClock = showRightClock
        self.centerClockFallback = centerClockFallback
    }
}

/// Pure contextual priority and slot resolution for the external-display Balanced Glance bar (spec 0065).
public enum BalancedGlanceResolver {
    /// Resolves which contextual content, secondary indicator, companion, and clock appear in the bar.
    public static func resolve(_ input: BalancedGlanceInput) -> BalancedGlanceLayout {
        let center = resolveCenter(input)
        let secondary = resolveSecondary(input, center: center)
        let hasWorkingAgent = nonEmpty(input.workingAgentLabel) != nil

        return BalancedGlanceLayout(
            showLeftCompanion: input.closedCompanion,
            showCompanionAlertDot: input.pendingRequestsCount > 0 || hasWorkingAgent,
            center: center,
            secondary: secondary,
            showRightClock: input.closedClock,
            centerClockFallback: !input.closedCompanion && input.closedClock && center == .idle
        )
    }

    private static func resolveCenter(_ input: BalancedGlanceInput) -> BalancedGlanceCenter {
        if input.pendingRequestsCount > 0 {
            let title = nonEmpty(input.pendingRequestTitle) ?? "AI Request"
            return .pendingRequest(title: title, count: input.pendingRequestsCount)
        }
        if let name = nonEmpty(input.headphonesName) {
            return .headphones(name: name)
        }
        if let label = nonEmpty(input.workingAgentLabel) {
            return .aiWorking(label: label)
        }
        switch input.focusPhase {
        case .running(let seconds, let progress):
            return .focus(secondsRemaining: seconds, progress: progress, paused: false)
        case .paused(let seconds, let progress):
            return .focus(secondsRemaining: seconds, progress: progress, paused: true)
        case .idle:
            break
        }
        if input.showMusic, let title = nonEmpty(input.nowPlayingTitle) {
            return .music(title: title)
        }
        if input.showCalendar, let label = nonEmpty(input.upcomingEventLabel) {
            return .calendar(label: label)
        }
        if input.filesEnabled {
            if input.isDraggingFiles {
                return .fileDrop
            }
            if input.shelfCount > 0 {
                return .shelf(count: input.shelfCount)
            }
        }
        return .idle
    }

    private static func resolveSecondary(_ input: BalancedGlanceInput, center: BalancedGlanceCenter) -> BalancedGlanceSecondary {
        let isMusicCenter: Bool = if case .music = center { true } else { false }
        let isFocusCenter: Bool = if case .focus = center { true } else { false }

        if input.showMusic, nonEmpty(input.nowPlayingTitle) != nil, !isMusicCenter {
            return .musicArt
        }
        if !isFocusCenter {
            switch input.focusPhase {
            case .running(let seconds, let progress):
                return .focusCompact(secondsRemaining: seconds, progress: progress, paused: false)
            case .paused(let seconds, let progress):
                return .focusCompact(secondsRemaining: seconds, progress: progress, paused: true)
            case .idle:
                break
            }
        }
        return .none
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : value
    }
}
