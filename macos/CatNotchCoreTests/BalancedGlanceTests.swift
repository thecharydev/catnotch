import Foundation
import Testing
@testable import CatNotchCore

// MARK: - Priority ordering

@Suite(.tags(.unit, .multiDisplay))
struct BalancedGlanceUnitTests {

@Test func pendingRequestHasHighestPriority() {
    let input = BalancedGlanceInput(
        pendingRequestsCount: 2,
        pendingRequestTitle: "Claude · Allow Bash?",
        headphonesName: "AirPods Pro",
        workingAgentLabel: "Claude · swift test",
        focusPhase: .running(secondsRemaining: 900, progress: 0.4),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 3
    )

    let layout = BalancedGlanceResolver.resolve(input)
    #expect(layout.center == .pendingRequest(title: "Claude · Allow Bash?", count: 2))
    #expect(layout.showCompanionAlertDot)
    #expect(layout.showLeftCompanion)
    #expect(layout.showRightClock)
}

@Test func headphonesBeatAiWorkingAndLowerPriorities() {
    let input = BalancedGlanceInput(
        headphonesName: "WH-1000XM4",
        workingAgentLabel: "Claude · swift test",
        focusPhase: .running(secondsRemaining: 600, progress: 0.5),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 2
    )

    let layout = BalancedGlanceResolver.resolve(input)
    #expect(layout.center == .headphones(name: "WH-1000XM4"))
    #expect(layout.showLeftCompanion)
    #expect(layout.showRightClock)
}

@Test func aiWorkingBeatsFocusAndLowerPriorities() {
    let input = BalancedGlanceInput(
        workingAgentLabel: "2 agents working",
        focusPhase: .running(secondsRemaining: 1125, progress: 0.25),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 1
    )

    let layout = BalancedGlanceResolver.resolve(input)
    #expect(layout.center == .aiWorking(label: "2 agents working"))
    #expect(layout.showCompanionAlertDot)
}

@Test func focusRunningAndPausedBeatMusic() {
    let running = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        focusPhase: .running(secondsRemaining: 1125, progress: 0.25),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m"
    ))
    #expect(running.center == .focus(secondsRemaining: 1125, progress: 0.25, paused: false))

    let paused = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        focusPhase: .paused(secondsRemaining: 420, progress: 0.72),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m"
    ))
    #expect(paused.center == .focus(secondsRemaining: 420, progress: 0.72, paused: true))
}

@Test func musicBeatsCalendarAndFiles() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 4
    ))
    #expect(layout.center == .music(title: "Midnight City — M83"))
}

@Test func calendarBeatsFiles() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 4
    ))
    #expect(layout.center == .calendar(label: "Design Sync in 8m"))
}

@Test func fileDropBeatsShelfCount() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        isDraggingFiles: true,
        shelfCount: 4
    ))
    #expect(layout.center == .fileDrop)
}

@Test func shelfCountShowsWhenNotDragging() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        isDraggingFiles: false,
        shelfCount: 3
    ))
    #expect(layout.center == .shelf(count: 3))
}

// MARK: - Enabled-feature gating

@Test func disabledMusicDoesNotShowInCenterOrSecondary() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        showMusic: false,
        focusPhase: .running(secondsRemaining: 300, progress: 0.5),
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(layout.center == .focus(secondsRemaining: 300, progress: 0.5, paused: false))
    #expect(layout.secondary == .none)

    let fallbackToCalendar = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        showMusic: false,
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Standup in 5m"
    ))
    #expect(fallbackToCalendar.center == .calendar(label: "Standup in 5m"))
    #expect(fallbackToCalendar.secondary == .none)
}

@Test func disabledCalendarFallsThroughToFilesOrIdle() {
    let toShelf = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        showCalendar: false,
        upcomingEventLabel: "Standup in 5m",
        shelfCount: 2
    ))
    #expect(toShelf.center == .shelf(count: 2))

    let toIdle = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        showCalendar: false,
        upcomingEventLabel: "Standup in 5m"
    ))
    #expect(toIdle.center == .idle)
}

@Test func disabledFilesSuppressesDropAndShelf() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        filesEnabled: false,
        isDraggingFiles: true,
        shelfCount: 5
    ))
    #expect(layout.center == .idle)
}

// MARK: - Secondary deduplication

@Test func musicInCenterDoesNotDuplicateMusicInSecondary() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(layout.center == .music(title: "Midnight City — M83"))
    #expect(layout.secondary == .none)
}

@Test func focusInCenterDoesNotDuplicateFocusInSecondary() {
    let withoutMusic = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        focusPhase: .running(secondsRemaining: 500, progress: 0.5)
    ))
    #expect(withoutMusic.center == .focus(secondsRemaining: 500, progress: 0.5, paused: false))
    #expect(withoutMusic.secondary == .none)

    let withMusic = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        focusPhase: .running(secondsRemaining: 500, progress: 0.5),
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(withMusic.center == .focus(secondsRemaining: 500, progress: 0.5, paused: false))
    #expect(withMusic.secondary == .musicArt)
}

@Test func higherPriorityCenterShowsFocusCompactWhenMusicIsAbsent() {
    let running = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        workingAgentLabel: "Claude · swift test",
        focusPhase: .running(secondsRemaining: 750, progress: 0.5)
    ))
    #expect(running.center == .aiWorking(label: "Claude · swift test"))
    #expect(running.secondary == .focusCompact(secondsRemaining: 750, progress: 0.5, paused: false))

    let paused = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        headphonesName: "AirPods Pro",
        focusPhase: .paused(secondsRemaining: 120, progress: 0.8)
    ))
    #expect(paused.center == .headphones(name: "AirPods Pro"))
    #expect(paused.secondary == .focusCompact(secondsRemaining: 120, progress: 0.8, paused: true))
}

@Test func higherPriorityCenterShowsMusicArtWhenMusicIsPlaying() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        pendingRequestsCount: 1,
        pendingRequestTitle: "Codex · Question",
        focusPhase: .running(secondsRemaining: 750, progress: 0.5),
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(layout.center == .pendingRequest(title: "Codex · Question", count: 1))
    #expect(layout.secondary == .musicArt)
}

// MARK: - Clock, companion, alert dot, and idle fallback

@Test func clockIsNeverEvictedByMusicOrHeadphones() {
    let withMusic = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedClock: true,
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(withMusic.showRightClock)

    let withHeadphones = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedClock: true,
        headphonesName: "AirPods Pro"
    ))
    #expect(withHeadphones.showRightClock)

    let hiddenClock = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedClock: false,
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(!hiddenClock.showRightClock)
}

@Test func companionAlertDotReflectsPendingOrWorkingAgents() {
    let idle = BalancedGlanceResolver.resolve(BalancedGlanceInput())
    #expect(!idle.showCompanionAlertDot)

    let blankWorking = BalancedGlanceResolver.resolve(BalancedGlanceInput(workingAgentLabel: "   "))
    #expect(!blankWorking.showCompanionAlertDot)

    let working = BalancedGlanceResolver.resolve(BalancedGlanceInput(workingAgentLabel: "Claude · swift test"))
    #expect(working.showCompanionAlertDot)

    let pending = BalancedGlanceResolver.resolve(BalancedGlanceInput(pendingRequestsCount: 1))
    #expect(pending.showCompanionAlertDot)
    #expect(pending.center == .pendingRequest(title: "AI Request", count: 1))
}

@Test func centerClockFallbackAppliesOnlyWhenIdleWithoutCompanion() {
    let fallback = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: false,
        closedClock: true
    ))
    #expect(fallback.center == .idle)
    #expect(!fallback.showLeftCompanion)
    #expect(fallback.showRightClock)
    #expect(fallback.centerClockFallback)

    let withCompanion = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: true,
        closedClock: true
    ))
    #expect(!withCompanion.centerClockFallback)

    let withoutClock = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: false,
        closedClock: false
    ))
    #expect(!withoutClock.centerClockFallback)

    let nonIdle = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: false,
        closedClock: true,
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(!nonIdle.centerClockFallback)
}

// MARK: - All-features-disabled and narrow-display combinations

@Test func allFeaturesDisabledRendersEmptyIdleBarWithoutFallbackClock() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: false,
        closedClock: false,
        showMusic: false,
        showCalendar: false,
        filesEnabled: false,
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m",
        isDraggingFiles: true,
        shelfCount: 4
    ))

    #expect(layout == BalancedGlanceLayout(
        showLeftCompanion: false,
        showCompanionAlertDot: false,
        center: .idle,
        secondary: .none,
        showRightClock: false,
        centerClockFallback: false
    ))
}

@Test func allOptionalFeaturesDisabledStillSurfacesUrgentAiAndFocusWithoutMusicSecondary() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        closedCompanion: false,
        closedClock: false,
        showMusic: false,
        showCalendar: false,
        filesEnabled: false,
        pendingRequestsCount: 1,
        pendingRequestTitle: "Claude · Allow Bash?",
        focusPhase: .running(secondsRemaining: 600, progress: 0.5),
        nowPlayingTitle: "Midnight City — M83",
        upcomingEventLabel: "Design Sync in 8m"
    ))

    #expect(layout.center == .pendingRequest(title: "Claude · Allow Bash?", count: 1))
    #expect(layout.secondary == .focusCompact(secondsRemaining: 600, progress: 0.5, paused: false))
    #expect(layout.showCompanionAlertDot)
    #expect(!layout.showLeftCompanion)
    #expect(!layout.showRightClock)
}

@Test func narrowDisplayClampsBarWidthWhileResolvingAllThreeZones() {
    // 800pt wide scaled external display clamps configured 280pt down to floor(800 * 0.34) = 272pt.
    let barSize = NotchSize.externalBarSize(
        screenWidth: 800,
        menuBarHeight: 24,
        layout: .balancedGlance,
        configuredWidth: 280
    )
    #expect(barSize.width == 272)
    #expect(barSize.height == 24)
    #expect(barSize.width - 2 * NotchLayout.closedInsetBalanced == 244)

    // Resolver still produces deterministic three-zone output for narrow displays.
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        pendingRequestsCount: 1,
        pendingRequestTitle: "Claude · Allow Bash?",
        nowPlayingTitle: "Midnight City — M83"
    ))
    #expect(layout.showLeftCompanion)
    #expect(layout.center == .pendingRequest(title: "Claude · Allow Bash?", count: 1))
    #expect(layout.secondary == .musicArt)
    #expect(layout.showRightClock)
}

@Test func negativeCountsEmptyStringsAndIdleFocusResolveToIdle() {
    let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
        pendingRequestsCount: -2,
        pendingRequestTitle: "",
        headphonesName: "   ",
        workingAgentLabel: "",
        focusPhase: .idle,
        nowPlayingTitle: "",
        upcomingEventLabel: "  ",
        isDraggingFiles: false,
        shelfCount: -5
    ))
    #expect(layout.center == .idle)
    #expect(layout.secondary == .none)
    #expect(!layout.showCompanionAlertDot)
}
}
