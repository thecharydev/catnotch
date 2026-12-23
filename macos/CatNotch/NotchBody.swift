import AppKit
import Carbon.HIToolbox
import SwiftUI
import CatNotchCore

@MainActor @Observable
final class NotchModel {
    var isOpen = false
    /// Active one-time launch experience (Move to Applications or first-launch welcome).
    var launchMode: LaunchMode = .idle
    var welcomeTransitioningToHome = false
    var welcomeCatTarget: CGRect?
    var onLaunchDismiss: (() -> Void)?
    var onInstallCollapse: (() -> Void)?
    var onWelcomeBeginHome: (() -> Void)?
    var onWelcomeComplete: (() -> Void)?
    var onboardingSessionID = UUID()
    var onboardingStep: OnboardingStep = .features
    var onboardingDraft = OnboardingDraft()
    var onboardingDetectedProviders: Set<LimitsProvider> = []
    var onChooseOnboardingPhoto: (() -> URL?)?
    var onOnboardingSkip: (() -> Void)?
    var onOnboardingFinish: ((OnboardingDraft) -> Void)?
    /// Open only because a Claude request is waiting and the pointer is elsewhere: the request alone, no page, no dock.
    var peek = false
    /// The lock on the dock: the Notch stays open with the pointer away, until it is unlocked (Electron's pin).
    var locked = false
    /// The pointer is on the Notch (or its dock), so a locked Notch shows the dock again.
    var pointerInside = false
    var hover: NotchHover
    /// Width of the black hardware cutout, 0 on a display without one.
    var cutout: CGFloat = 0
    var style = NotchStyle.black
    var flavor = Flavor.mocha
    var tint = NotchTint()
    /// The cat's coat, an accent name from the flavour (nil is Mauve).
    var coatName: String?
    var coat: UInt32? { coatName.map(flavor.accent(named:)) }
    /// The companion: who it is and the three motion switches (all off until saved on).
    var character = CompanionCharacter.catppuccin
    /// Whose colour the Notch wears: `character`, or for a photo the one before it.
    var accentCharacter = CompanionCharacter.catppuccin
    var accent: UInt32 { accentCharacter.accent(flavor: flavor, coat: coat) }
    var photo: FileRef?
    var companionLook = false
    var companionSleeps = false
    var companionReacts = false
    /// The ambient glow while music plays.
    var ambientVideo = true
    var closedClock = false
    /// Sections switched off in Settings.
    var pagesOff = Set<NotchPage>()
    var showAvatar = true
    var showMusic = true
    var homeOrder = HomeTile.defaultOrder
    var pageOrder = NotchPage.reorderableDefaultOrder
    var draggingHomeTile: HomeTile?
    var draggingNotchPage: NotchPage?
    var cancelHomeTileDrag: (() -> Void)?
    var onHomeOrderChanged: (([HomeTile]) -> Void)?
    var onPageOrderChanged: (([NotchPage]) -> Void)?
    /// How wide each side of the closed Notch is on a hardware notch; follows what the closed Notch shows.
    var wing = NotchSize.wing
    var closedCompanion = true
    var page = NotchPage.home {
        willSet {
            if case .slide(let direction) = NotchLayout.pageTransition(isOpen: isOpen, wasOpen: isOpen, from: page, to: newValue, order: [.home] + pageOrder) {
                pageDirection = direction
            }
        }
    }
    /// Direction of the most recent Page switch while open, read at transition time so incoming and outgoing Pages agree.
    var pageDirection: NotchLayout.PageDirection = .forward
    /// The companion's clock is unfolded to the day's wave, which makes its tile wider.
    var dayOpen = false
    /// The Calendar page's chosen day; lives here so a key can move it.
    var calendarDay: Date?
    /// The month the Calendar page shows (its first day). Lives here because the Notch is as tall as the month has weeks.
    var calendarMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))!
    /// A file is being dragged over the open Notch, so the shelf shows where it goes.
    var fileDrag = false
    /// Per-display identifier and UI-local state (spec 0065).
    var displayID: UInt32 = 0
    var claudeOpen: Bool = false
    var claudeShut: Bool = false
    var shelfShowAll: Bool = false
    var screenshotsShowAll: Bool = false
    var shelfSelection: Set<UUID> = []
    var screenshotsSelection: Set<String> = []
    var externalBarLayout: ExternalBarLayout = .balancedGlance
    var externalBarWidth: CGFloat = 380
    var menuBarHeight: CGFloat = 25
    /// Which Files-page section has intentional keyboard focus (set by click/interaction, never by hover).
    enum FilesSection: Equatable { case shelf, screenshots }
    var activeFilesSection: FilesSection?
    /// Approximate grid column count for arrow-key navigation when expanded.
    var filesGridColumns: Int = 7
    /// Preserves unfinished task input across collapse/reopen without holding field focus.
    var taskDraft = ""
    /// Called when the open size changes, so the panel can follow it.
    var resized: (() -> Void)?
    /// Called when the lock is pressed, so the panel can look again.
    var onLock: (() -> Void)?

    init(open: CGSize) { hover = NotchHover(closed: NotchSize.fallback, open: open) }
}

/// The colour the companion lends the Notch, as Electron's one `accent`: the cat's face, a bot's own colour, white for a
/// photo. Set once on `NotchView`; the views that used fixed colours read it.
private struct CompanionAccentKey: EnvironmentKey { static let defaultValue = Color(hex: 0xcba6f7) }
extension EnvironmentValues {
    var companionAccent: Color {
        get { self[CompanionAccentKey.self] }
        set { self[CompanionAccentKey.self] = newValue }
    }
}

private struct NotchTintKey: EnvironmentKey { static let defaultValue = NotchTint() }
extension EnvironmentValues {
    var notchTint: NotchTint {
        get { self[NotchTintKey.self] }
        set { self[NotchTintKey.self] = newValue }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

/// The Notch's outline, Vibe Notch's `NotchShape`: the sides sit `topCornerRadius` in from the frame's edge, and the top
/// corners curve outward into the screen's edge (the concave flare of the MacBook's own notch). Both radii animate, so the
/// flare swells as the Notch opens and tightens as it closes, rather than the corners popping in and out. Quadratic curves.
private struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var closesTopEdge = true

    var rimShape: Self {
        var rim = self
        rim.closesTopEdge = false
        return rim
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set { (topCornerRadius, bottomCornerRadius) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let t = topCornerRadius, b = bottomCornerRadius
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t), control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY), control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b), control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - t, y: rect.minY))
        if closesTopEdge { p.closeSubpath() }
        return p
    }
}

/// A behind-window blur that looks the same whether or not the panel is key. SwiftUI materials and Liquid Glass render
/// differently in a key window, and the panel becomes key when clicked, so the colour shifted on every click.
private struct ActiveBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active // not .followsWindowActiveState, the default
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// The Notch's fill, the same in every window state. Black is solid; Transparent is the flavour as a flat colour like
/// the Electron version (nothing captured); Glass is the flavour over a blur of the desktop behind it.
private struct NotchFill<S: Shape>: View {
    let style: NotchStyle
    let flavor: Flavor
    let shape: S
    var rimShape: S? = nil
    @Environment(\.notchTint) private var tint

    var body: some View {
        fill.overlay { if let rim = tint.rim { (rimShape ?? shape).stroke(Color(hex: rim).opacity(0.5), lineWidth: 1) } }
    }

    @ViewBuilder private var fill: some View {
        let base = Color(hex: tint.fill ?? flavor.base)
        switch style {
        case .black: shape.fill(.black)
        case .transparent: shape.fill(base.opacity(tint.opacity))
        case .glass: ActiveBlur().overlay(base.opacity(tint.opacity * 0.65)).clipShape(shape) // 0.45 at the default 0.7
        }
    }
}

/// The closed clock: 12-hour, with a small AM or PM. Redraws on the minute, no timer of ours.
/// What the closed Notch's left side holds, most urgent first.
private enum ClosedLeft { case headphones, focus, companion, clock, none }

struct ClosedClock: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            let text = WallClock.text(context.date)
            HStack(alignment: .firstTextBaseline, spacing: 3) { // the Electron Notch's sizes and tints
                Text(text.time).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                Text(text.meridiem).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.45))
            }
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1) // keeps it readable over a light wallpaper
        }
    }
}

/// A ring that fills to `fraction`, starting at the top.
struct FocusRing: View {
    let fraction: Double
    let width: CGFloat
    var color = Color.white
    var running = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.18), lineWidth: width)
            Circle().trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(reduceMotion ? .easeOut(duration: 0.14) : (running ? .linear(duration: 1) : .easeOut(duration: 0.25)), value: fraction)
    }
}

/// What the closed Notch says while a session runs: the ring draining and the time left, in the clock's place.
private struct ClosedFocus: View {
    var focus: FocusModel
    @Environment(\.companionAccent) private var accent

    var body: some View {
        HStack(spacing: 6) {
            FocusRing(fraction: 1 - focus.progress, width: 2, color: accent).frame(width: 11, height: 11)
            Text(FocusLength.clock(seconds: focus.remaining)).font(.system(size: 10, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(.white.opacity(0.8))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Focus, \(FocusLength.clock(seconds: focus.remaining)) left")
    }
}

/// The focus tile on the Focus & tasks view: ring, time, today's tally and the controls.
private struct FocusTile: View {
    var focus: FocusModel
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var time: String {
        switch focus.phase {
        case .idle: FocusLength.format(focus.minutes)
        case .running, .paused: FocusLength.clock(seconds: focus.remaining)
        case .finished: "Break"
        }
    }

    var body: some View {
        let today = focus.today
        HStack(spacing: 16) {
            FocusRing(fraction: focus.phase == .idle ? 1 : focus.progress, width: 6, color: accent, running: focus.phase == .running)
                .opacity(focus.phase == .idle ? 0.35 : 1)
                .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 4) {
                Text(focus.phase.title.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.55))
                Text(time).font(.system(size: 26, weight: .semibold).monospacedDigit()).foregroundStyle(focus.phase == .idle ? .white : accent)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: time)
                Text(today.sessions == 0 ? "No sessions today" : "Today: \(today.sessions) \(today.sessions == 1 ? "session" : "sessions"), \(Int(today.minutes)) min")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
            }
            VStack(spacing: 6) {
                Button {
                    withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) { focus.toggle() }
                } label: {
                    Text(focus.phase.action).font(.system(size: 12, weight: .semibold)).foregroundStyle(focus.phase == .running ? .white : .black)
                        .frame(width: 64).padding(.vertical, 6).background(Capsule().fill(focus.phase == .running ? .white.opacity(0.1) : accent))
                }
                if focus.phase != .idle {
                    Button("Reset") {
                        withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) { focus.reset() }
                    }
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .buttonStyle(.tactile(.pill))
        }
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: focus.phase)
    }
}

/// Circular checkbox shared between `TaskRow` and `TasksTileRow`.
private struct TaskCheckbox: View {
    let done: Bool
    let hovering: Bool
    let accent: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(done ? Color.white.opacity(0.6) : (hovering ? accent.opacity(0.25) : .clear))
            Circle()
                .strokeBorder(done ? Color.white.opacity(0.6) : (hovering ? accent : Color.white.opacity(done ? 0.3 : 0.35)), lineWidth: 1.2)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.56, weight: .bold))
                    .foregroundStyle(.black)
            } else if hovering {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.56, weight: .bold))
                    .foregroundStyle(accent)
            }
        }
        .frame(width: size, height: size)
    }
}

/// One task: the whole row ticks it, the cross (on hover) removes it.
struct TaskRow: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let task: StoreTask
    var tasks: TaskModel
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 9) {
            Button {
                withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { tasks.toggle(task.id) }
            } label: {
                HStack(spacing: 9) {
                    TaskCheckbox(done: task.done, hovering: hovering, accent: accent, size: 15)
                    Text(task.label)
                        .font(.system(size: 12.5))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(.white.opacity(task.done ? 0.35 : 0.9))
                        .strikethrough(task.done)
                    if let dueLabel = task.dueLabel() {
                        Text(dueLabel)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(task.done ? 0.28 : 0.6))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.white.opacity(task.done ? 0.04 : 0.09)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.interactiveRow(cornerRadius: 6, baseOpacity: 0, hoverOpacity: 0))
            .accessibilityLabel("\(task.label), \(task.done ? "done" : "not done")")

            Button {
                withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { tasks.remove(task.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.tactile(.icon, destructive: true))
            .foregroundStyle(.white.opacity(hovering ? 0.8 : 0.28))
            .accessibilityLabel("Delete task")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(hovering ? 0.07 : 0)))
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: hovering)
        .animation(NotchMotion.list(reduceMotion: reduceMotion), value: task.done)
        .onHover { hovering = $0 }
    }
}

/// The task list: a framed input bar, the open tasks, and completed tasks below.
private struct TasksList: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var tasks: TaskModel
    @Bindable var model: NotchModel
    @FocusState private var inputFocused: Bool

    var body: some View {
        let open = tasks.open, done = tasks.done
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                TextField("What needs doing", text: $model.taskDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused($inputFocused)
                    .onChange(of: model.taskDraft) { if model.taskDraft.count > StoreData.taskMaxLength { model.taskDraft = String(model.taskDraft.prefix(StoreData.taskMaxLength)) } }
                    .onSubmit {
                        withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) {
                            tasks.add(model.taskDraft)
                            model.taskDraft = ""
                        }
                    }
                if !open.isEmpty {
                    Text("\(open.count)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.12)))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                        .contentTransition(.numericText(value: Double(open.count)))
                }
                if !done.isEmpty {
                    Button {
                        withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { tasks.clearDone() }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.tactile(.icon, destructive: true))
                    .help("Clear \(done.count) completed")
                    .accessibilityLabel("Clear completed tasks")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.07)))
            .notchFocusBorder(focused: inputFocused, accent: accent, cornerRadius: 10)

            if open.isEmpty && done.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "checklist")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.3))
                    Text("Nothing left")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("Type the next thing above.")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.32))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(open, id: \.id) {
                            TaskRow(task: $0, tasks: tasks)
                                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                        }
                        if !done.isEmpty {
                            if !open.isEmpty {
                                Rectangle()
                                    .fill(.white.opacity(0.1))
                                    .frame(height: 1)
                                    .padding(.vertical, 5)
                                    .padding(.horizontal, 4)
                                    .transition(.opacity)
                            }
                            ForEach(done, id: \.id) {
                                TaskRow(task: $0, tasks: tasks)
                                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97)))
                            }
                        }
                    }
                    .animation(NotchMotion.list(reduceMotion: reduceMotion), value: open.map(\.id))
                    .animation(NotchMotion.list(reduceMotion: reduceMotion), value: done.map(\.id))
                }
                .scrollIndicators(.never)
            }
        }
        .animation(NotchMotion.list(reduceMotion: reduceMotion), value: open.isEmpty && done.isEmpty)
    }
}

/// Album art, or a note on grey when the player published none.
private struct Art: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack { Color.white.opacity(0.12); Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.white.opacity(0.5)) }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .accessibilityHidden(true)
    }
}

/// The closed Notch's art: it swells and eases back while audio plays. Read off the clock rather than a repeatForever
/// animation (that shared the wing resize's transaction and slid the art sideways); pauses when Reduce Motion is enabled.
struct PulsingArt: View {
    let image: NSImage?
    let tint: Color
    var playing = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let active = playing && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active)) { context in // paused: no frames at all
            let wave = active ? (1 - cos(context.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.2)) / 2 : 0
            Art(image: image, size: 16, radius: 4)
                .scaleEffect(1 + 0.18 * wave)
                .shadow(color: tint.opacity(0.35 + 0.5 * wave), radius: 2 + 3 * wave) // a glow in the art's colour that breathes with the swell
        }
        .frame(width: 16, height: 16)
        .accessibilityElement()
        .accessibilityLabel(playing ? "Playing" : "Paused")
    }
}

/// Reports the pointer entering and leaving whatever it is the background of. It was written when `onHover` seemed to
/// wait for a click; the real cause was the panel's hosting view not calling `super` on mouse events (fixed in
/// NotchPanel.swift), so plain `onHover` works too.
struct PointerOver: NSViewRepresentable {
    var onChange: (Bool) -> Void

    final class Area: NSView {
        var onChange: (Bool) -> Void = { _ in }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }
        /// A resize re-makes the tracking area and AppKit can say "entered" or "exited" again with the pointer never having
        /// moved, so only a real change is passed on.
        private var inside = false
        override func mouseEntered(with event: NSEvent) {
            guard !inside else { return }
            inside = true
            onChange(true)
        }
        override func mouseExited(with event: NSEvent) {
            if let window, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) { return }
            guard inside else { return }
            inside = false
            onChange(false)
        }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.onChange = onChange }
}

/// The progress bar like the macOS one: a thin track filled in the accent colour, a dot on hover or drag, and the
/// time played and left under it. It ticks only while the track plays.
private struct TrackProgress: View {
    let track: NowPlaying
    var onSeek: (TimeInterval) -> Void
    @State private var scrub: Double?
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !track.isPlaying || scrub != nil)) { context in
            let fraction = scrub ?? track.fraction(at: context.date)
            let elapsed = fraction * track.duration
            let thumbVisible = hovering || scrub != nil
            let fillAnimation: Animation? = (track.isPlaying && scrub == nil && !reduceMotion) ? .linear(duration: 0.25) : nil
            VStack(spacing: 1) {
                GeometryReader { geo in
                    let height: CGFloat = thumbVisible ? 6 : 4
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(Color.accentColor)
                            .frame(width: max(height, geo.size.width * fraction))
                            .animation(fillAnimation, value: fraction)
                        // The dot sits at the playhead while the pointer is on the bar or dragging.
                        Circle().fill(.white).frame(width: 12, height: 12).shadow(color: .black.opacity(0.3), radius: 2)
                            .scaleEffect(thumbVisible || reduceMotion ? 1 : 0.6)
                            .offset(x: min(max(0, geo.size.width * fraction - 6), geo.size.width - 12))
                            .opacity(thumbVisible ? 1 : 0)
                            .animation(fillAnimation, value: fraction)
                    }
                    .frame(height: height)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .pointerCursor()
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { scrub = min(1, max(0, $0.location.x / geo.size.width)) }
                        .onEnded { value in
                            onSeek(min(1, max(0, value.location.x / geo.size.width)) * track.duration)
                            scrub = nil
                        })
                    .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: thumbVisible)
                }
                .frame(height: 14)
                .background(PointerOver { hovering = $0 })
                HStack {
                    Text(TrackTime.text(elapsed))
                    Spacer()
                    Text("-" + TrackTime.text(track.duration - elapsed))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.7))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(TrackTime.text(track.fraction(at: Date()) * track.duration)) of \(TrackTime.text(track.duration))")
    }
}

/// The Home view's music tile, laid out like the macOS Now Playing: the art on the left, and beside it the title,
/// the artist, the controls and the progress bar. Neutral glass with only a hint of the art's colour.
private struct NowPlayingCard: View {
    var nowPlaying: NowPlayingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func control(_ symbol: String, _ label: String, _ key: Transport) -> some View {
        Button { nowPlaying.send(key) } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .frame(width: 40, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.tactile(.icon)).accessibilityLabel(label)
    }

    var body: some View {
        Group {
            if let track = nowPlaying.current {
                let trackKey = track.title + "|" + track.artist
                HStack(spacing: 12) {
                    Art(image: nowPlaying.art, size: 104, radius: 10)
                        .id(trackKey)
                        .transition(.opacity)
                    VStack(spacing: 4) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                            }
                            .id(trackKey)
                            .transition(.opacity)
                            Spacer(minLength: 4)
                            Image(systemName: "waveform").font(.system(size: 11))
                                .symbolEffect(.variableColor.iterative, isActive: track.isPlaying && !reduceMotion)
                                .foregroundStyle(.white.opacity(0.5)).accessibilityHidden(true)
                        }
                        HStack(spacing: 8) {
                            control("backward.fill", "Previous", .previous)
                            control(track.isPlaying ? "pause.fill" : "play.fill", track.isPlaying ? "Pause" : "Play", .playPause)
                            control("forward.fill", "Next", .next)
                        }
                        // A live stream has no length, so no bar.
                        if track.duration > 0 { TrackProgress(track: track, onSeek: nowPlaying.seek) } else { Spacer(minLength: 0) }
                    }
                }
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.2), value: trackKey)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(.white.opacity(0.35)).accessibilityHidden(true)
                    Text("Nothing playing").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .homeTile(width: NotchLayout.musicWidth, tint: nowPlaying.current == nil ? nil : nowPlaying.tint)
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .easeInOut(duration: 0.4), value: nowPlaying.tint)
    }
}

private struct HomeTileDragState {
    var tile: HomeTile?
    var offset: CGFloat = 0
    var startMinX: CGFloat = 0
    var preOrder: [HomeTile]?
    var cancelled = false
}

/// A compact Home tile showing the top open tasks with 1-click completion; tapping the tile opens Focus & tasks.
private struct TasksTile: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var model: NotchModel
    var tasks: TaskModel
    @State private var hovering = false

    var body: some View {
        let open = tasks.open
        let shown = Array(open.prefix(3))
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Tasks")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                if !open.isEmpty {
                    Text("\(open.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(.white.opacity(0.12)))
                        .contentTransition(.numericText(value: Double(open.count)))
                }
                Spacer(minLength: 0)
            }

            if open.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(accent.opacity(0.75))
                    Text("All clear")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(shown, id: \.id) { task in
                        TasksTileRow(task: task, tasks: tasks)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                    }
                    Spacer(minLength: 0)
                }
                .animation(NotchMotion.list(reduceMotion: reduceMotion), value: shown.map(\.id))
            }
        }
        .animation(NotchMotion.list(reduceMotion: reduceMotion), value: open.isEmpty)
        .homeTile(width: NotchLayout.tasksWidth, hovering: hovering)
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: hovering)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture { withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { model.page = .desk } }
        .pointerCursor()
        .help("Open Focus & tasks")
    }
}

private struct TasksTileRow: View {
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let task: StoreTask
    var tasks: TaskModel
    @State private var hovering = false

    var body: some View {
        Button {
            withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { tasks.toggle(task.id) }
        } label: {
            HStack(spacing: 7) {
                TaskCheckbox(done: false, hovering: hovering, accent: accent, size: 13)
                Text(task.label)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.white.opacity(0.88))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.interactiveRow(cornerRadius: 7, baseOpacity: 0, hoverOpacity: 0.08))
        .onHover { hovering = $0 }
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Complete \(task.label)")
    }
}

/// The Home row of reorderable tiles (`Companion`, `Tasks`, `Now Playing`, `AI Usage`), or the fallback clock when all are hidden.
private struct HomeTilesRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var model: NotchModel
    var focus: FocusModel
    var tasks: TaskModel
    var nowPlaying: NowPlayingModel
    var system: SystemModel
    var usage: UsageModel
    var nextEvent: AgendaEvent?

    @State private var commandHeld = NSEvent.modifierFlags.contains(.command)
    @State private var hoveredTile: HomeTile?
    @State private var drag = HomeTileDragState()
    @State private var monitors: [Any] = []

    private static let rowSpace = "homeRow"
    private static let swapSpring = Animation.spring(response: 0.25, dampingFraction: 0.82)

    static func visibleSet(model: NotchModel, tasks: TaskModel, nowPlaying: NowPlayingModel, usage: UsageModel) -> Set<HomeTile> {
        HomeTileOrder.visibleSet(
            showAvatar: model.showAvatar,
            deskEnabled: !model.pagesOff.contains(.desk),
            hasTasks: !tasks.open.isEmpty || !tasks.done.isEmpty,
            showMusic: model.showMusic,
            hasTrack: nowPlaying.hasTrack,
            usageAvailable: usage.available
        )
    }

    static func tileWidth(_ tile: HomeTile, model: NotchModel, usage: UsageModel) -> CGFloat {
        switch tile {
        case .companion: model.dayOpen ? NotchLayout.companionDayWidth : NotchLayout.companionWidth
        case .tasks: NotchLayout.tasksWidth
        case .music: NotchLayout.musicWidth
        case .usage: UsageTile.width(usage)
        }
    }

    private var visibleSet: Set<HomeTile> {
        Self.visibleSet(model: model, tasks: tasks, nowPlaying: nowPlaying, usage: usage)
    }

    private func tileWidth(_ tile: HomeTile) -> CGFloat {
        Self.tileWidth(tile, model: model, usage: usage)
    }

    @ViewBuilder
    private func tileView(_ tile: HomeTile) -> some View {
        switch tile {
        case .companion: CompanionTile(model: model, focus: focus, tasks: tasks, nowPlaying: nowPlaying)
        case .tasks: TasksTile(model: model, tasks: tasks)
        case .music: NowPlayingCard(nowPlaying: nowPlaying) // playing or paused; gone when stopped or stale
        case .usage: UsageTile(usage: usage, room: .infinity) // the Notch is as wide as its tiles
        }
    }

    private func dragGesture(for tile: HomeTile) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.rowSpace))
            .onChanged { value in
                guard !drag.cancelled else { return }
                let visible = visibleSet
                let currentVisible = HomeTileOrder.visible(in: model.homeOrder, visible: visible)
                let currentTiles: [(tile: HomeTile, width: CGFloat)] = currentVisible.map { ($0, tileWidth($0)) }
                guard let currentIndex = currentVisible.firstIndex(of: tile) else { return }

                if drag.tile == nil {
                    guard NSEvent.modifierFlags.contains(.command) else { return }
                    drag.tile = tile
                    model.draggingHomeTile = tile
                    drag.preOrder = model.homeOrder
                    drag.startMinX = HomeTileDrag.baseMinX(tiles: currentTiles, index: currentIndex, gap: NotchLayout.gap)
                }
                guard drag.tile == tile else { return }
                let step = HomeTileDrag.step(
                    tiles: currentTiles,
                    dragging: tile,
                    startMinX: drag.startMinX,
                    translation: value.translation.width,
                    gap: NotchLayout.gap
                )
                if step.targetIndex != currentIndex {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : Self.swapSpring) {
                        model.homeOrder = HomeTileOrder.move(model.homeOrder, tile: tile, toVisibleIndex: step.targetIndex, visible: visible)
                        drag.offset = step.offset
                    }
                } else {
                    drag.offset = step.offset
                }
            }
            .onEnded { _ in
                if drag.cancelled {
                    drag.cancelled = false
                    return
                }
                guard drag.tile == tile else { return }
                finishDrag(restore: nil)
            }
    }

    private func cancelDrag() {
        guard drag.tile != nil else { return }
        drag.cancelled = true
        finishDrag(restore: drag.preOrder)
    }

    private func syncDragCursor(visibleCount: Int) {
        if drag.tile != nil {
            HandCursor.setDrag(.closed)
        } else if commandHeld, hoveredTile != nil, visibleCount > 1 {
            HandCursor.setDrag(.open)
        } else {
            HandCursor.setDrag(.none)
        }
    }

    private func finishDrag(restore: [HomeTile]?) {
        let finalOrder = model.homeOrder
        let previousOrder = drag.preOrder
        withAnimation(reduceMotion ? .easeOut(duration: 0.14) : Self.swapSpring) {
            if let restore { model.homeOrder = restore }
            drag.tile = nil
            drag.offset = 0
        }
        model.draggingHomeTile = nil
        drag.preOrder = nil
        syncDragCursor(visibleCount: visibleSet.count)
        if restore == nil, let previousOrder, finalOrder != previousOrder {
            model.onHomeOrderChanged?(finalOrder)
        }
        model.onLock?()
    }

    var body: some View {
        let visible = HomeTileOrder.visible(in: model.homeOrder, visible: visibleSet)
        let canReorder = visible.count > 1
        VStack(spacing: 10) {
            HStack(spacing: NotchLayout.gap) {
                if visible.isEmpty {
                    TimeTile()
                } else {
                    ForEach(visible, id: \.self) { tile in
                        let isDragging = drag.tile == tile
                        let isReadyToDrag = canReorder && commandHeld && hoveredTile == tile && drag.tile == nil
                        tileView(tile)
                            .overlay {
                                if isReadyToDrag || isDragging {
                                    let card = RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    card.fill(.white.opacity(isDragging ? 0.04 : 0.06))
                                        .overlay(card.strokeBorder(.white.opacity(isDragging ? 0.45 : 0.38), lineWidth: 1.5))
                                        .allowsHitTesting(false)
                                }
                            }
                            .scaleEffect(reduceMotion ? 1 : (isDragging ? 1.03 : isReadyToDrag ? 1.012 : 1))
                            .shadow(color: .black.opacity(isDragging ? 0.35 : 0), radius: 10, y: 4)
                            .offset(x: isDragging ? drag.offset : 0)
                            .zIndex(isDragging ? 1 : 0)
                            .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: isReadyToDrag)
                            .animation(reduceMotion ? .easeOut(duration: 0.14) : Self.swapSpring, value: isDragging)
                            .onHover { inside in
                                if inside {
                                    hoveredTile = tile
                                } else if hoveredTile == tile {
                                    hoveredTile = nil
                                }
                                syncDragCursor(visibleCount: visible.count)
                            }
                            .highPriorityGesture(
                                dragGesture(for: tile),
                                isEnabled: (commandHeld || isDragging) && canReorder
                            )
                    }
                }
            }
            .coordinateSpace(name: Self.rowSpace)
            if let nextEvent { NextEventLine(event: nextEvent) }
        }
        .onChange(of: commandHeld) { _, _ in syncDragCursor(visibleCount: visibleSet.count) }
        .onChange(of: drag.tile) { _, _ in syncDragCursor(visibleCount: visibleSet.count) }
        .onChange(of: visible.count) { _, count in syncDragCursor(visibleCount: count) }
        .onAppear {
            commandHeld = NSEvent.modifierFlags.contains(.command)
            drag.cancelled = false
            model.cancelHomeTileDrag = cancelDrag
            let updateFlags: (NSEvent) -> Void = { event in
                commandHeld = event.modifierFlags.contains(.command)
            }
            monitors = [
                NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: updateFlags),
                NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in updateFlags(event); return event },
            ].compactMap { $0 }
        }
        .onDisappear {
            monitors.forEach(NSEvent.removeMonitor)
            monitors = []
            hoveredTile = nil
            drag.cancelled = false
            HandCursor.setDrag(.none)
            model.cancelHomeTileDrag = nil
            if model.draggingHomeTile != nil {
                finishDrag(restore: drag.preOrder)
            }
        }
    }
}

/// The most used apps, in a column hanging from the screen's edge beside the open Notch (the Electron version's apps tray).
private struct AppsTray: View {
    var system: SystemModel
    let style: NotchStyle
    let flavor: Flavor

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12)
        VStack(spacing: 14) {
            ForEach(system.apps.prefix(2)) { app in
                Button { system.launch(app) } label: { Image(nsImage: app.icon).resizable().frame(width: 32, height: 32).frame(width: 34, height: 34) }
                    .buttonStyle(.tactile(.icon)).help(app.name).accessibilityLabel("Open \(app.name)")
            }
        }
        .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 6)
        .background(NotchFill(style: style, flavor: flavor, shape: shape))
        .overlay(shape.strokeBorder(.white.opacity(0.07)))
        .task { system.refreshApps() } // the Notch opening is the moment to look again; it skips itself when it looked recently
    }
}

/// The Notch's two springs, the Electron version's (stiffness 224/damping 24 and 195/28) and Vibe Notch's: a soft,
/// slightly bouncy open and a critically damped close, so it settles without overshooting its edge.
let notchOpenSpring = NotchMotion.openSpring
let notchCloseSpring = NotchMotion.closeSpring
/// Moving between pages, and the Notch resizing to fit one: open, as in Electron where a resize uses the open spring.
let notchPageSpring = NotchMotion.pageSpring

/// Directional horizontal slide for switching Pages while open. Reads `direction` dynamically during the transition phase
/// so rapid reversals always move the incoming and outgoing Pages along the same axis.
private struct PageSlideTransition: Transition {
    let incoming: Bool
    let direction: @MainActor @Sendable () -> NotchLayout.PageDirection

    func body(content: Content, phase: TransitionPhase) -> some View {
        let dir = MainActor.assumeIsolated { direction() }
        let sign: CGFloat = dir == .forward ? 1 : -1
        let active = incoming ? (phase == .willAppear) : (phase == .didDisappear)
        let offsetX: CGFloat = active ? (incoming ? 32 * sign : -26 * sign) : 0
        let scale: CGFloat = active ? (incoming ? 0.96 : 0.97) : 1
        content
            .offset(x: offsetX)
            .scaleEffect(scale)
            .opacity(active ? 0 : 1)
    }
}

/// Builds the open/close transition for the Notch interior (top-anchored unfold, or opacity crossfade under Reduce Motion).
private func notchOpenTransition(reduceMotion: Bool) -> AnyTransition {
    let fadeOut = AnyTransition.opacity.animation(.easeOut(duration: 0.15))
    if reduceMotion {
        return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.18)), removal: fadeOut)
    }
    return .asymmetric(
        insertion: .scale(scale: 0.8, anchor: .top).combined(with: .opacity).animation(.smooth(duration: 0.35)),
        removal: fadeOut)
}

/// Builds the directional slide transition for switching Pages while open, falling back to crossfade under Reduce Motion.
private func notchSwitchTransition(reduceMotion: Bool, direction: @escaping @MainActor @Sendable () -> NotchLayout.PageDirection) -> AnyTransition {
    if reduceMotion { return notchOpenTransition(reduceMotion: true) }
    return .asymmetric(
        insertion: AnyTransition(PageSlideTransition(incoming: true, direction: direction)).animation(notchPageSpring),
        removal: AnyTransition(PageSlideTransition(incoming: false, direction: direction)).animation(.easeOut(duration: 0.15)))
}

/// What the dock and the apps tray come in with: a beat after the Notch (Electron's 0.04s and 0.06s), and out fast.
private func chromeTransition(delay: Double, anchor: UnitPoint, offset: CGSize, reduceMotion: Bool) -> AnyTransition {
    if reduceMotion {
        return .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.15)),
            removal: .opacity.animation(.easeOut(duration: 0.12))
        )
    }
    return .asymmetric(
        insertion: .scale(scale: 0.92, anchor: anchor).combined(with: .offset(offset)).combined(with: .opacity)
            .animation(notchOpenSpring.delay(delay)),
        removal: .scale(scale: 0.94, anchor: anchor).combined(with: .opacity).animation(.easeOut(duration: 0.12)))
}

/// The circles that move between views. The white highlight slides to the chosen one.
private struct ViewSwitcher: View {
    @Binding var page: NotchPage
    let pages: [NotchPage]
    @Binding var pageOrder: [NotchPage]
    @Binding var draggingPage: NotchPage?
    let style: NotchStyle
    let flavor: Flavor
    @Binding var locked: Bool
    /// A newer version is known or installed: an up-arrow button next to the gear opens Settings.
    var updateIndicator = false
    var updateInstalled = false
    var onLock: () -> Void
    var onPageOrderChanged: (([NotchPage]) -> Void)?
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var dragStartIndex = 0
    @State private var dragOffset: CGFloat = 0
    @State private var preOrder: [NotchPage]?
    @State private var hoveredReorderable: NotchPage?
    @State private var commandHeld = NSEvent.modifierFlags.contains(.command)
    @State private var flagsMonitor: Any?

    private static let tabSpace = "notch-tab-strip"
    private static let tabWidth: CGFloat = 24
    private static let tabGap: CGFloat = 3
    private static let swapSpring = Animation.spring(response: 0.28, dampingFraction: 0.82)

    private var visibleReorderable: [NotchPage] {
        pages.filter { $0 != .home }
    }

    private func syncDragCursor(reorderableCount: Int) {
        if draggingPage != nil {
            HandCursor.setDrag(.closed)
        } else if commandHeld, hoveredReorderable != nil, reorderableCount > 1 {
            HandCursor.setDrag(.open)
        } else {
            HandCursor.setDrag(.none)
        }
    }

    private func tabDragGesture(for item: NotchPage) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.tabSpace))
            .onChanged { value in
                guard item != .home else { return }
                let visible = visibleReorderable
                guard visible.count > 1, let currentIndex = visible.firstIndex(of: item) else { return }
                if draggingPage == nil {
                    guard NSEvent.modifierFlags.contains(.command) else { return }
                    draggingPage = item
                    preOrder = pageOrder
                    dragStartIndex = currentIndex
                    syncDragCursor(reorderableCount: visible.count)
                }
                guard draggingPage == item else { return }
                let step = NotchPageDrag.step(
                    count: visible.count,
                    startIndex: currentIndex,
                    translation: value.translation.width - CGFloat(currentIndex - dragStartIndex) * (Self.tabWidth + Self.tabGap),
                    tabWidth: Self.tabWidth,
                    gap: Self.tabGap
                )
                if step.targetIndex != currentIndex {
                    let visibleSet = Set(visible)
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : Self.swapSpring) {
                        pageOrder = NotchPageOrder.move(pageOrder, page: item, toVisibleIndex: step.targetIndex, visible: visibleSet)
                        dragOffset = step.offset
                    }
                } else {
                    dragOffset = step.offset
                }
            }
            .onEnded { _ in
                guard draggingPage == item else { return }
                let finalOrder = pageOrder
                let previousOrder = preOrder
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : Self.swapSpring) {
                    draggingPage = nil
                    dragOffset = 0
                }
                preOrder = nil
                syncDragCursor(reorderableCount: visibleReorderable.count)
                if let previousOrder, finalOrder != previousOrder {
                    onPageOrderChanged?(finalOrder)
                }
                onLock()
            }
    }

    var body: some View {
        let reorderableCount = visibleReorderable.count
        HStack(spacing: Self.tabGap) {
            ForEach(pages, id: \.self) { item in
                let isDragging = draggingPage == item
                let isReadyToDrag = item != .home && reorderableCount > 1 && commandHeld && hoveredReorderable == item && draggingPage == nil
                Button {
                    guard draggingPage == nil else { return }
                    withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { page = item }
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item == page ? .black : .white.opacity(0.6))
                        .frame(width: Self.tabWidth, height: Self.tabWidth)
                        .background {
                            if item == page {
                                if reduceMotion {
                                    Circle().fill(.white).transition(.opacity)
                                } else {
                                    Circle().fill(.white).matchedGeometryEffect(id: "highlight", in: highlight)
                                }
                            } else if isReadyToDrag || isDragging {
                                Circle().strokeBorder(.white.opacity(isDragging ? 0.55 : 0.35), lineWidth: 1.2)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.tactile(.icon))
                .offset(x: isDragging ? dragOffset : 0)
                .zIndex(isDragging ? 1 : 0)
                .scaleEffect(reduceMotion ? 1 : (isDragging ? 1.08 : isReadyToDrag ? 1.04 : 1))
                .onHover { over in
                    guard item != .home else { return }
                    if over { hoveredReorderable = item }
                    else if hoveredReorderable == item { hoveredReorderable = nil }
                    syncDragCursor(reorderableCount: reorderableCount)
                }
                .simultaneousGesture(tabDragGesture(for: item))
                .help(item == .home ? item.label : (reorderableCount > 1 ? "\(item.label) (⌘+drag to reorder)" : item.label))
                .accessibilityLabel(item.label)
                .accessibilityAddTraits(item == page ? .isSelected : [])
            }
            Capsule().fill(.white.opacity(0.1)).frame(width: 1, height: 14).padding(.horizontal, 2)
            // The lock: pinning is something you can see and do. Locked, it is the white circle like the chosen view.
            Button {
                let lockAnim: Animation = reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.25)
                withAnimation(lockAnim) { locked.toggle() }
                onLock()
            } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(locked ? .black : .white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background {
                        if locked {
                            Circle().fill(.white)
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.75).combined(with: .opacity))
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(.tactile(.icon))
            .help(locked ? "Unlock" : "Keep open")
            .accessibilityLabel(locked ? "Unlock" : "Keep open")
            .accessibilityAddTraits(locked ? .isSelected : [])
            if updateIndicator {
                Button { NotificationCenter.default.post(name: .openSettings, object: "updates") } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(updateInstalled ? .green : .orange)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.tactile(.icon))
                .help(updateInstalled ? "Update installed — restart to use it" : "Update available")
                .accessibilityLabel(updateInstalled ? "Update installed, restart to use it" : "Update available")
            }
            Button { NotificationCenter.default.post(name: .openSettings, object: nil) } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.tactile(.icon))
            .help("Settings")
            .accessibilityLabel("Settings")
            // Quit sits at the dock's end, like the Electron version's power button.
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.tactile(.icon))
            .help("Quit CatNotch")
            .accessibilityLabel("Quit CatNotch")
        }
        .coordinateSpace(name: Self.tabSpace)
        .padding(.horizontal, 4)
        .frame(height: 32)
        .background(NotchFill(style: style, flavor: flavor, shape: Capsule())) // the dock wears the Notch's own fill
        .overlay(Capsule().strokeBorder(.white.opacity(0.08)))
        .onAppear {
            commandHeld = NSEvent.modifierFlags.contains(.command)
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                let next = event.modifierFlags.contains(.command)
                if next != commandHeld {
                    commandHeld = next
                    syncDragCursor(reorderableCount: visibleReorderable.count)
                }
                return event
            }
        }
        .onDisappear {
            if let flagsMonitor {
                NSEvent.removeMonitor(flagsMonitor)
                self.flagsMonitor = nil
            }
            if draggingPage != nil {
                draggingPage = nil
                dragOffset = 0
                preOrder = nil
            }
            HandCursor.setDrag(.none)
        }
    }
}

struct NotchView: View {
    var model: NotchModel
    var focus: FocusModel
    var tasks: TaskModel
    var nowPlaying: NowPlayingModel
    var agenda: AgendaModel
    var shelf: ShelfModel
    var screenshots: ScreenshotModel
    var system: SystemModel
    var usage: UsageModel
    var claude: ClaudeModel
    var update: UpdateModel
    @State private var dropTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The next timed event today, for Home's line. ponytail: read when the view re-evaluates, so the line can outlive its event
    /// until the next change; a clock-driven refresh if that is noticed.
    private var nextEvent: AgendaEvent? {
        guard agenda.eventsAccess == .granted && agenda.showCalendar else { return nil }
        return Agenda.nextToday(Agenda.visible(agenda.events, hidden: agenda.hidden).filter { $0.kind == .event }, now: Date())
    }

    private var homeVisibleSet: Set<HomeTile> {
        HomeTilesRow.visibleSet(model: model, tasks: tasks, nowPlaying: nowPlaying, usage: usage)
    }

    private func homeTileWidth(_ tile: HomeTile) -> CGFloat {
        HomeTilesRow.tileWidth(tile, model: model, usage: usage)
    }

    /// What the open Notch holds on the current page, sized as the Electron Notch sizes it.
    private func pageContent() -> CGSize {
        switch model.launchMode {
        case .moveToApplications:
            return CGSize(width: 320, height: 122)
        case .welcome:
            if !model.welcomeTransitioningToHome {
                return CGSize(width: 240, height: 102)
            }
        case .onboarding:
            return OnboardingDraft.contentSize(for: model.onboardingStep, style: model.style)
        case .idle:
            break
        }
        switch model.page {
        case .home:
            let visible = homeVisibleSet
            let widths: [CGFloat] = HomeTileOrder.visible(in: model.homeOrder, visible: visible).map(homeTileWidth)
            let tiles = widths.isEmpty ? [NotchLayout.timeWidth] : widths // the time is the last resort, when nothing else shows
            return NotchLayout.homeContent(tiles: tiles, nextEvent: nextEvent != nil)
        case .desk: return NotchLayout.deskContent
        case .calendar: return agenda.showCalendar ? NotchLayout.calendarContent(weeks: Agenda.weeks(model.calendarMonth)) : NotchLayout.filesContent
        case .reminders: return NotchLayout.remindersContent
        case .files: return (screenshots.showAll || shelf.showAll) ? NotchLayout.screenshotsContent : NotchLayout.filesContent
        case .claude: return NotchLayout.claudeSessionsContent(count: claude.sessions.count)
        }
    }

    /// What each side of the closed Notch measures, so the wings fit it.
    @State private var leftWidth: CGFloat = 0
    @State private var rightWidth: CGFloat = 0
    /// Previous open page and strip height so shrinking after a Request or Finished alert uses `notchCloseSpring`.
    @State private var lastPage: NotchPage?
    @State private var lastStripHeight: CGFloat?

    var body: some View {
        let closed = model.hover.closed
        let wing = NotchSize.wing(content: max(leftWidth, rightWidth)) // fitted to what the closed Notch shows
        let request = model.launchMode == .idle ? claude.requests.first : nil
        let finished = model.launchMode == .idle && request == nil ? claude.finished : nil
        let stripOnly = model.peek && (request != nil || finished != nil)
        let stripHeight = request?.stripHeight(open: model.claudeOpen) ?? finished.map { _ in NotchLayout.claudeFinished }
        let content = stripHeight.map { NotchLayout.withStrip(stripOnly ? nil : pageContent(), strip: $0) } ?? pageContent()
        let wanted = NotchLayout.open(content: content, closedHeight: closed.height)
        // On a hardware notch the closed shape overlaps the real one a little, so no edge of it shows around ours.
        let bleed = model.cutout > 0 ? NotchLayout.cutoutBleed : 0
        let size = model.isOpen ? wanted : CGSize(width: closed.width + 2 * bleed, height: closed.height + (model.cutout > 0 ? 1 : 0))
        // Vibe Notch's radii: the top ones flare into the screen's edge and the bottom ones round it, all animated with the size.
        // The frame is `2 * top` wider than the Notch, since the shape's sides sit `top` in from its edge.
        let top = model.isOpen ? NotchLayout.openEar : NotchLayout.ear
        let shape = NotchShape(topCornerRadius: top, bottomCornerRadius: model.isOpen ? 24 : 14)
        let frameSize = CGSize(width: size.width + 2 * top, height: size.height)
        let spring = model.isOpen ? NotchMotion.open(reduceMotion: reduceMotion) : NotchMotion.close(reduceMotion: reduceMotion)
        let resizeCurve = NotchLayout.resizeCurve(
            isOpen: model.isOpen, page: model.page, previousPage: lastPage ?? model.page,
            stripHeight: stripHeight, previousStripHeight: lastStripHeight)
        let openResizeSpring: Animation? = switch resizeCurve {
        case .open: NotchMotion.page(reduceMotion: reduceMotion)
        case .close: NotchMotion.close(reduceMotion: reduceMotion)
        case nil: nil
        }
        let pendingExternalRim = model.cutout == 0 && !model.isOpen && !claude.requests.isEmpty && !model.peek
        VStack(spacing: 4) {
        ZStack(alignment: .top) {
            NotchFill(style: (model.launchMode == .idle || model.launchMode == .onboarding) ? model.style : .black, flavor: model.flavor, shape: shape, rimShape: shape.rimShape)
                .overlay {
                    if pendingExternalRim {
                        shape.rimShape.stroke(Color(hex: model.tint.rim ?? model.accent).opacity(0.65), lineWidth: 1.2)
                            .transition(.opacity)
                    }
                }
                .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: pendingExternalRim)
            // The hardware cutout stays black in every style, so the Notch still grows out of it.
            // Its bottom corners are curved like the real notch's, or a square block would poke out of them.
            if model.cutout > 0 {
                UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14).fill(.black)
                    .frame(width: model.cutout + 2 * bleed, height: closed.height)
            }

            // The ambient glow along the bottom of Home while music plays, in the companion's colour. It is only made while
            // it shows, so a closed Notch or another page has no player running; Reduce Motion shows a static gradient.
            let ambient = model.isOpen && !stripOnly && model.page == .home && model.ambientVideo && model.showMusic && nowPlaying.isPlaying
            Group {
                if ambient {
                    Group {
                        if reduceMotion {
                            LinearGradient(colors: [.clear, Color(hex: model.accent).opacity(0.18)], startPoint: .top, endPoint: .bottom)
                        } else {
                            AmbientVideo(shift: AmbientShift(accent: model.accent))
                        }
                    }
                    .frame(width: frameSize.width, height: size.height * 0.9)
                    .frame(width: frameSize.width, height: size.height, alignment: .bottom)
                    .clipShape(shape)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 0.8), value: ambient)

            if model.isOpen {
                Group {
                    switch model.launchMode {
                    case .moveToApplications:
                        MoveToApplicationsView(
                            onSuccessCollapse: { model.onInstallCollapse?() },
                            onDismiss: { model.onLaunchDismiss?() }
                        )
                    case .welcome:
                        if model.welcomeTransitioningToHome {
                            let homeSize = pageContent()
                            pageView
                                .frame(width: homeSize.width, height: homeSize.height, alignment: .top)
                                .coordinateSpace(name: "homePage")
                                .transition(.opacity)
                        } else {
                            Color.clear
                        }
                    case .onboarding:
                        OnboardingView(
                            model: model,
                            initialDraft: model.onboardingDraft,
                            detectedProviders: model.onboardingDetectedProviders,
                            onChoosePhoto: { model.onChooseOnboardingPhoto?() },
                            onSkip: { model.onOnboardingSkip?() },
                            onFinish: { draft in model.onOnboardingFinish?(draft) }
                        )
                        .id(model.onboardingSessionID)
                    case .idle:
                        VStack(spacing: NotchLayout.gap) {
                            if let request {
                                ClaudeStrip(
                                    request: request,
                                    count: claude.requests.count,
                                    accent: Color(hex: model.accent),
                                    claude: claude,
                                    displayID: model.displayID,
                                    open: Bindable(model).claudeOpen,
                                    shut: Bindable(model).claudeShut
                                )
                                .id(request.id)
                            }
                            if let finished {
                                ClaudeFinishedBanner(
                                    banner: finished,
                                    claude: claude,
                                    displayID: model.displayID
                                )
                                .id(finished.id)
                            }
                            if !stripOnly {
                                let pageSize = pageContent()
                                ZStack(alignment: .top) {
                                    pageView
                                        .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
                                        .id(model.page)
                                        .transition(notchSwitchTransition(reduceMotion: reduceMotion, direction: { model.pageDirection }))
                                }
                                .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
                            }
                        }
                        .animation(NotchMotion.swap(reduceMotion: reduceMotion), value: request?.id)
                        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: finished?.id)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, NotchLayout.side).padding(.bottom, NotchLayout.bottom)
                .padding(.top, closed.height + NotchLayout.topGap)
                // Laid out once at the open size and only uncovered as the shape springs around it, never squeezed into the
                // growing frame (it reflowed and repainted on every frame of the spring, and an outgoing page kept squashing).
                .frame(width: wanted.width, height: wanted.height, alignment: .top)
                .transition(notchOpenTransition(reduceMotion: reduceMotion))
            } else if model.cutout == 0 && model.externalBarLayout == .balancedGlance {
                BalancedGlanceBar(
                    model: model,
                    claude: claude,
                    focus: focus,
                    nowPlaying: nowPlaying,
                    agenda: agenda,
                    shelf: shelf,
                    system: system,
                    accent: Color(hex: model.accent),
                    reduceMotion: reduceMotion
                )
                .padding(.horizontal, NotchLayout.closedInsetBalanced)
                .frame(width: size.width, height: closed.height)
            } else {
                // The Electron Notch's closed bar: what is happening on the left, inset from the edge (8pt on a hardware notch,
                // 20pt on the pill); the time on the right. Nothing is drawn inside the cutout.
                let left: ClosedLeft = system.headphones != nil ? .headphones : focus.phase == .running ? .focus : model.closedCompanion ? .companion : model.closedClock ? .clock : .none
                let rightClock = model.closedClock && left != .clock && left != .headphones && !(model.showMusic && nowPlaying.hasTrack) // the clock moves over when the left has something else
                ZStack {
                    Group {
                        switch left {
                        case .headphones: ClosedHeadphones(name: system.headphones ?? "")
                        case .focus: ClosedFocus(focus: focus)
                        // The companion (the ghost unless chosen), at rest: a still picture, so a closed Notch costs no frames.
                        case .companion:
                            if model.character == .photo { ClosedPhoto(photo: model.photo, flavor: model.flavor) }
                            else { CompanionStill(character: model.character, flavor: model.flavor, coat: model.coat, size: 20) }
                        case .clock: ClosedClock()
                        case .none: EmptyView()
                        }
                    }
                    .fixedSize() // hug the content: a flexible frame would take all the room offered and read as a full wing
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { leftWidth = $0 }
                    .id(left)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) {
                        if rightClock { ClosedClock().transition(.opacity) }
                        if model.showMusic && nowPlaying.hasTrack { PulsingArt(image: nowPlaying.art, tint: nowPlaying.tint, playing: nowPlaying.isPlaying).transition(.opacity) } // the art on the right, swelling and easing back while playing, still when paused
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { rightWidth = $0 }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: left)
                .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: rightClock)
                .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: nowPlaying.hasTrack)
                .padding(.horizontal, model.cutout > 0 ? NotchLayout.closedInset : NotchLayout.closedInsetPill)
                .frame(width: size.width, height: closed.height)
            }
        }
        // Top aligned: a taller page's content is at its full height at once while this frame springs to it, and a centred
        // frame would shift the whole Notch up by half the difference until the spring settles.
        .frame(width: frameSize.width, height: frameSize.height, alignment: .top)
        .coordinateSpace(name: "notchRoot")
        .clipShape(shape)
        // Vibe Notch's soft shadow while open, which fades in and out with the spring. Black only: a shadow shows through
        // a translucent fill.
        .shadow(color: model.isOpen && model.style == .black ? .black.opacity(0.7) : .clear, radius: 6)
        .onChange(of: model.page) { // the day and month are chosen per visit: leaving Calendar gives the arrows back to sections
            if model.page != .calendar { model.calendarDay = nil; model.calendarMonth = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: Date()))! }
        }
        .onChange(of: wing, initial: true) { // the closed Notch is as wide as what it shows, on a hardware notch
            model.wing = wing
            if model.cutout > 0 { model.hover.closed.width = model.cutout + 2 * wing }
        }
        .animation(model.isOpen ? NotchMotion.page(reduceMotion: reduceMotion) : NotchMotion.close(reduceMotion: reduceMotion), value: closed.width)
        .onChange(of: wanted, initial: true) {
            model.hover.open = wanted
            if model.isOpen { model.resized?() }
        } // the hit area and the panel follow the page while open, without resizing the window mid-close
        .onChange(of: model.isOpen) {
            if model.isOpen {
                model.resized?()
                lastStripHeight = stripHeight
                lastPage = model.page
            } else {
                lastStripHeight = nil
            }
        }
        .onChange(of: stripHeight, initial: true) { lastStripHeight = model.isOpen ? stripHeight : nil }
        .onChange(of: model.page, initial: true) { lastPage = model.page }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: drop) // files dropped anywhere on the open Notch go on the shelf
        .overlay(alignment: .topTrailing) { // outside the clip, in the panel's side room
            if model.isOpen && model.launchMode == .idle && !stripOnly && !system.apps.isEmpty {
                AppsTray(system: system, style: model.style, flavor: model.flavor)
                    .offset(x: 48)
                    .transition(chromeTransition(delay: 0.06, anchor: .topLeading, offset: CGSize(width: -10, height: 0), reduceMotion: reduceMotion))
            }
        }
            // The dock hangs under the open Notch as its own pill, like the Electron version, and pops in a beat after it.
            // Locked open, the dock steps away until the pointer is back on the Notch (as in Electron), so a locked Notch is
            // just its content; hovering brings it back, and the lock with it.
            if model.isOpen && model.launchMode == .idle && !stripOnly && (!model.locked || model.pointerInside) {
                ViewSwitcher(page: Bindable(model).page,
                             pages: NotchPage.shown(calendar: agenda.showCalendar, off: model.pagesOff, order: model.pageOrder),
                             pageOrder: Bindable(model).pageOrder,
                             draggingPage: Bindable(model).draggingNotchPage,
                             style: model.style,
                             flavor: model.flavor,
                             locked: Bindable(model).locked,
                             updateIndicator: update.showNotchIndicator,
                             updateInstalled: update.isInstalled,
                             onLock: { model.onLock?() },
                             onPageOrderChanged: { order in model.onPageOrderChanged?(order) })
                    .transition(chromeTransition(delay: 0.04, anchor: .top, offset: CGSize(width: 0, height: -10), reduceMotion: reduceMotion))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if model.isOpen, model.launchMode == .welcome {
                WelcomeAnimationView(
                    flavor: model.flavor,
                    coat: model.coat,
                    closedHeight: closed.height,
                    homePageSize: pageContent(),
                    targetFrame: model.welcomeCatTarget,
                    onBeginHomeTransition: { model.onWelcomeBeginHome?() },
                    onComplete: { model.onWelcomeComplete?() }
                )
                .mask(alignment: .top) {
                    shape.frame(width: frameSize.width, height: frameSize.height)
                }
            }
        }
        .animation(spring, value: model.isOpen)
        .animation(openResizeSpring, value: wanted) // open resizes glide; shrinking from a strip uses the critically damped close spring without fighting close
        .environment(\.colorScheme, .dark) // materials stay dark whatever the system appearance is
        .environment(\.companionAccent, Color(hex: model.accent))
        .environment(\.notchTint, model.tint)
        .ignoresSafeArea() // a hardware notch would otherwise push the drawing below the hit rect
    }

    @ViewBuilder private func closedBarContent(size: CGSize, closed: CGSize) -> some View {
        if model.cutout == 0 && model.externalBarLayout == .balancedGlance {
            BalancedGlanceBar(
                model: model,
                claude: claude,
                focus: focus,
                nowPlaying: nowPlaying,
                agenda: agenda,
                shelf: shelf,
                system: system,
                accent: Color(hex: model.accent),
                reduceMotion: reduceMotion,
                barWidth: size.width
            )
            .padding(.horizontal, NotchLayout.balancedInset(for: size.width))
            .frame(width: size.width, height: closed.height)
        } else {
            let left: ClosedLeft = system.headphones != nil ? .headphones : focus.phase == .running ? .focus : model.closedCompanion ? .companion : model.closedClock ? .clock : .none
            let rightClock = model.closedClock && left != .clock && left != .headphones && !(model.showMusic && nowPlaying.hasTrack)
            ZStack {
                Group {
                    switch left {
                    case .headphones: ClosedHeadphones(name: system.headphones ?? "")
                    case .focus: ClosedFocus(focus: focus)
                    case .companion:
                        if model.character == .photo { ClosedPhoto(photo: model.photo, flavor: model.flavor) }
                        else { CompanionStill(character: model.character, flavor: model.flavor, coat: model.coat, size: 20) }
                    case .clock: ClosedClock()
                    case .none: EmptyView()
                    }
                }
                .fixedSize()
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { leftWidth = $0 }
                .id(left)
                .transition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    if rightClock { ClosedClock().transition(.opacity) }
                    if model.showMusic && nowPlaying.hasTrack { PulsingArt(image: nowPlaying.art, tint: nowPlaying.tint, playing: nowPlaying.isPlaying).transition(.opacity) }
                }
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { rightWidth = $0 }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: left)
            .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: rightClock)
            .animation(reduceMotion ? .linear(duration: 0.12) : .easeOut(duration: 0.18), value: nowPlaying.hasTrack)
            .padding(.horizontal, model.cutout > 0 ? NotchLayout.closedInset : NotchLayout.closedInsetPill)
            .frame(width: size.width, height: closed.height)
        }
    }
    @ViewBuilder private var pageView: some View {
        switch model.page {
        case .desk:
            // Focus tile in a fixed column, centred in it and in the row's height; the list fills the rest and scrolls
            // inside the page's own size, so nothing moves as the time, buttons or tasks change.
            HStack(alignment: .center, spacing: 28) {
                FocusTile(focus: focus)
                    .frame(width: 330, height: NotchLayout.deskContent.height, alignment: .center)
                    .offset(y: -4) // optically centred: the closed bar above is taller than the padding below
                TasksList(tasks: tasks, model: model).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: NotchLayout.deskContent.width, height: NotchLayout.deskContent.height, alignment: .top)
        case .home:
            HomeTilesRow(
                model: model, focus: focus, tasks: tasks, nowPlaying: nowPlaying,
                system: system, usage: usage, nextEvent: nextEvent
            )
            .task(id: usage.available) { if usage.available { await usage.poll() } } // looks again every 30 s while Home is open
        case .calendar where agenda.showCalendar:
            CalendarPage(agenda: agenda, tasks: tasks, month: Bindable(model).calendarMonth, selected: Bindable(model).calendarDay)
        case .claude:
            ClaudeSessionsPage(claude: claude, accent: Color(hex: model.accent))
        case .reminders:
            RemindersPage(agenda: agenda)
        default:
            FilesPage(model: model, shelf: shelf, screenshots: screenshots, targeted: dropTargeted || model.fileDrag)
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard providers.contains(where: { $0.hasItemConformingToTypeIdentifier("public.file-url") }) else { return false }
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { [shelf, model] url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in
                    model.fileDrag = false
                    shelf.add([url])
                    withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { model.page = .files }
                }
            }
        }
        return true
    }
}

// 900pt wide: the Focus & tasks page alone is 720pt, and a narrower frame clips the Notch.
#Preview("Notch open", traits: .fixedLayout(width: 900, height: 340)) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-preview")
    let store = CatNotchStore(directory: dir, legacyDirectory: dir)
    let model = NotchModel(open: CGSize(width: 620, height: 300))
    return NotchView(model: model, focus: FocusModel(store: store), tasks: TaskModel(store: store),
                     nowPlaying: NowPlayingModel(store: store), agenda: AgendaModel(store: store),
                     shelf: ShelfModel(store: store), screenshots: ScreenshotModel(store: store),
                     system: SystemModel(), usage: UsageModel(store: store), claude: ClaudeModel(store: store), update: UpdateModel(store: store))
        .background(.gray.opacity(0.3))
        // ponytail: preview only, hovering anywhere in the frame opens it; the real hit area is the panel's pointer tracking
        .onHover { model.isOpen = $0 }
}

/// The photo companion on the closed bar, a 20pt circle; the ghost until (or if) the picture loads. Loaded once per picture.
struct ClosedPhoto: View {
    let photo: FileRef?
    let flavor: Flavor
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFill().frame(width: 20, height: 20).clipShape(Circle()) }
            else { CompanionStill(character: .ghost, flavor: flavor, size: 20) }
        }
        .task(id: photo) { image = CompanionTile.thumbnail(photo) }
    }
}
