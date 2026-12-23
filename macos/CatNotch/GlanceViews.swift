import SwiftUI
import CatNotchCore

/// What the closed Notch says for a moment when headphones connect, in the clock's place.
struct ClosedHeadphones: View {
    let name: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "headphones").font(.system(size: 10, weight: .semibold))
            Text(name).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: 38, alignment: .leading) // a long name shrinks to fit the wing
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) connected")
    }
}

extension View {
    /// The card every Home tile shares, like the Electron Notch's row: one height, a pale pane with a hairline edge,
    /// and optionally a hint of a colour (the album art's).
    func homeTile(width: CGFloat, tint: Color? = nil, hovering: Bool = false) -> some View {
        padding(12).frame(width: width, height: NotchLayout.tile)
            .background {
                let card = RoundedRectangle(cornerRadius: 18, style: .continuous)
                card.fill(.white.opacity(0.1))
                    .overlay(card.fill((tint ?? .clear).opacity(0.14)))
                    .overlay(card.strokeBorder(.white.opacity(hovering ? 0.26 : 0.14)))
            }
    }
}

/// "6 AM" for a minute of the day.
private func hhmm(_ minute: Int) -> String { "\(minute / 60 % 12 == 0 ? 12 : minute / 60 % 12) \(minute < 720 ? "AM" : "PM")" }
/// "3h 21m", "45m".
private func span(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60)h \(String(format: "%02d", minutes % 60))m" : "\(minutes)m" }

/// The clock beside the companion, as the Electron card's Clock mode: the time, the date and one line about the light
/// (sunrise and sunset are fixed at 6 AM and 6 PM, as there). Unfolded, the day is one wave through a horizon with the sun
/// (or the moon) riding it. Redraws on the minute.
struct ClockMode: View {
    var expanded: Bool
    @Environment(\.companionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let sunrise = 6 * 60, sunset = 18 * 60
    private static let height: CGFloat = 44
    private nonisolated static let horizon: CGFloat = 25, amplitude: CGFloat = 17 // read inside the nonisolated Canvas closure

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date, clock = WallClock.text(now)
            let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
            let up = minute >= Self.sunrise && minute < Self.sunset
            let note = up ? "\(span(Self.sunset - minute)) of daylight left" : "Sunrise in \(span((Self.sunrise - minute + 1440) % 1440))"
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(clock.time).font(.system(size: 28, weight: .semibold).monospacedDigit()).tracking(-1.2)
                        Text(clock.meridiem).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                    }
                    if expanded { // the date belongs with the time, stacked beside it
                        VStack(alignment: .leading, spacing: 3) {
                            Text(now.formatted(.dateTime.weekday(.wide))).font(.system(size: 11, weight: .semibold))
                            Text(now.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                        }
                        .transition(.opacity)
                    }
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 4) {
                        wave(minute: minute, up: up)
                        Text(note).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                    }
                    .transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).font(.system(size: 11, weight: .semibold))
                        Label(up ? "\(span(Self.sunset - minute)) left" : "Up in \(span((Self.sunrise - minute + 1440) % 1440))", systemImage: up ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(up ? accent : .white.opacity(0.7)).labelStyle(.titleAndIcon)
                    }
                    .transition(.opacity)
                }
            }
            .animation(NotchMotion.swap(reduceMotion: reduceMotion), value: expanded)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(clock.time) \(clock.meridiem), \(now.formatted(.dateTime.weekday(.wide).day().month(.wide))), \(note)")
        }
    }

    /// One cosine over the day, peaking at midday and crossing the horizon at sunrise and sunset.
    private func wave(minute: Int, up: Bool) -> some View {
        Canvas { context, size in
            let w = size.width, h = Self.horizon
            func y(_ t: Double) -> CGFloat { h + Self.amplitude * CGFloat(cos(2 * .pi * t)) }
            var path = Path()
            for i in 0...120 { let t = Double(i) / 120; let p = CGPoint(x: w * t, y: y(t)); i == 0 ? path.move(to: p) : path.addLine(to: p) }
            var day = Path()
            day.move(to: CGPoint(x: w * 0.25, y: h))
            for i in 30...90 { let t = Double(i) / 120; day.addLine(to: CGPoint(x: w * t, y: y(t))) }
            day.addLine(to: CGPoint(x: w * 0.75, y: h)); day.closeSubpath()
            context.fill(day, with: .linearGradient(Gradient(colors: [accent.opacity(0.22), accent.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: h)); $0.addLine(to: CGPoint(x: w, y: h)) }, with: .color(.white.opacity(0.22)), lineWidth: 1)
            context.stroke(path, with: .color(.white.opacity(0.13)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            let t = Double(minute) / 1440
            context.stroke(path.trimmedPath(from: 0, to: t), with: .color(accent.opacity(0.8)), style: StrokeStyle(lineWidth: 2, lineCap: .round)) // the part already gone
            for (at, label) in [(0.25, hhmm(Self.sunrise)), (0.75, hhmm(Self.sunset))] {
                context.fill(Path(ellipseIn: CGRect(x: w * at - 1.6, y: h - 1.6, width: 3.2, height: 3.2)), with: .color(.white.opacity(0.45)))
                context.draw(Text(label).font(.system(size: 8, weight: .medium).monospacedDigit()).foregroundStyle(.white.opacity(0.4)),
                             at: CGPoint(x: w * at + (at == 0.25 ? -5 : 5), y: h - 4), anchor: at == 0.25 ? .bottomTrailing : .bottomLeading)
            }
            let here = CGPoint(x: w * t, y: y(t))
            if up {
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: accent, radius: 5))
                    layer.fill(Path(ellipseIn: CGRect(x: here.x - 4.3, y: here.y - 4.3, width: 8.6, height: 8.6)), with: .color(accent))
                }
            } else {
                context.fill(Path(ellipseIn: CGRect(x: here.x - 4.3, y: here.y - 4.3, width: 8.6, height: 8.6)), with: .color(.white.opacity(0.9)))
                context.fill(Path(ellipseIn: CGRect(x: here.x - 2.3, y: here.y - 5.8, width: 8.6, height: 8.6)), with: .color(Color(hex: 0x0d0f14)))
            }
        }
        .frame(height: Self.height)
    }
}

/// The time on its own, when there is no companion, music or usage to lead with (the Electron time tile): "Monday afternoon",
/// the clock, the date.
struct TimeTile: View {
    private static let part = [(5, "night"), (12, "morning"), (17, "afternoon"), (21, "evening")]

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date, hour = Calendar.current.component(.hour, from: now)
            let part = Self.part.last { hour >= $0.0 }?.1 ?? "night"
            let clock = WallClock.text(now)
            VStack(alignment: .leading, spacing: 8) {
                Text("\(now.formatted(.dateTime.weekday(.wide))) \(part)".uppercased())
                    .font(.system(size: 8.5, weight: .bold)).tracking(1).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(clock.time).font(.system(size: 32, weight: .semibold).monospacedDigit()).tracking(-1)
                    Text(clock.meridiem).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                }
                Text(now.formatted(.dateTime.day().month(.wide))).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .homeTile(width: NotchLayout.timeWidth)
    }
}

/// One line under the tiles: the next event today and when it starts. Nothing when there is none.
struct NextEventLine: View {
    let event: AgendaEvent

    var body: some View {
        TimelineView(.everyMinute) { context in
            (Text(event.displayTitle).fontWeight(.semibold).foregroundStyle(.white.opacity(0.85)) + Text(" \(Agenda.until(event, now: context.date))"))
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity)
        }
        .frame(height: NotchLayout.nextEventLine)
    }
}

/// Three-zone collapsed bar for external displays without a hardware cutout (spec 0065).
struct BalancedGlanceBar: View {
    var model: NotchModel
    var claude: ClaudeModel
    var focus: FocusModel
    var nowPlaying: NowPlayingModel
    var agenda: AgendaModel
    var shelf: ShelfModel
    var system: SystemModel
    let accent: Color
    let reduceMotion: Bool
    var barWidth: CGFloat = NotchSize.defaultExternalWidth

    private var isCompact: Bool { barWidth <= 220 }

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let layout = BalancedGlanceResolver.resolve(glanceInput)
            let centerKey = centerIdentity(layout.center)
            HStack(spacing: isCompact ? 5 : 8) {
                if layout.showLeftCompanion {
                    leftZone(showAlertDot: layout.showCompanionAlertDot)
                        .fixedSize()
                }

                centerZone(layout: layout)
                    .id(centerKey)
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .layoutPriority(1)

                if hasRightZone(layout) {
                    rightZone(layout: layout)
                        .fixedSize()
                }
            }
            .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: centerKey)
            .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: layout.secondary)
            .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: layout.showCompanionAlertDot)
        }
    }

    // MARK: - Zones

    private func leftZone(showAlertDot: Bool) -> some View {
        Group {
            if model.character == .photo {
                ClosedPhoto(photo: model.photo, flavor: model.flavor)
            } else {
                CompanionStill(character: model.character, flavor: model.flavor, coat: model.coat, size: isCompact ? 18 : 20)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showAlertDot {
                Circle()
                    .fill(claude.requests.isEmpty ? accent : .orange)
                    .frame(width: 5, height: 5)
                    .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                    .transition(.opacity)
            }
        }
    }

    @ViewBuilder
    private func centerZone(layout: BalancedGlanceLayout) -> some View {
        switch layout.center {
        case .pendingRequest(let title, let count):
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if count > 1 {
                    Text("(\(count))")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
            .accessibilityElement(children: .combine)

        case .headphones(let name):
            HStack(spacing: 5) {
                Image(systemName: "headphones")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

        case .aiWorking(let label):
            HStack(spacing: 5) {
                WorkingIndicatorDot(color: accent, reduceMotion: reduceMotion)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

        case .focus(let secondsRemaining, let progress, let paused):
            HStack(spacing: 5) {
                FocusRing(fraction: 1 - progress, width: 2, color: accent, running: !paused)
                    .frame(width: 12, height: 12)
                Text(FocusLength.clock(seconds: TimeInterval(secondsRemaining)))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                if !(isCompact && hasRightZone(layout)) {
                    Text(paused ? "Paused" : "Focus")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)

        case .music(let title):
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(title)

        case .calendar(let label):
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

        case .fileDrop:
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Drop to Shelf")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

        case .shelf(let count):
            HStack(spacing: 5) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.65))
                Text("\(count) on shelf")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)

        case .idle:
            if layout.centerClockFallback {
                ClosedClock()
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    private func rightZone(layout: BalancedGlanceLayout) -> some View {
        HStack(spacing: isCompact ? 5 : 7) {
            if case .music = layout.center, layout.secondary == .none {
                PulsingArt(image: nowPlaying.art, tint: nowPlaying.tint, playing: nowPlaying.isPlaying)
            }
            switch layout.secondary {
            case .none:
                EmptyView()
            case .musicArt:
                PulsingArt(image: nowPlaying.art, tint: nowPlaying.tint, playing: nowPlaying.isPlaying)
            case .focusCompact(let secondsRemaining, let progress, let paused):
                HStack(spacing: 4) {
                    FocusRing(fraction: 1 - progress, width: 2, color: accent, running: !paused)
                        .frame(width: 11, height: 11)
                    Text(FocusLength.clock(seconds: TimeInterval(secondsRemaining)))
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.8))
                }
                .accessibilityElement(children: .combine)
            }

            if layout.showRightClock && !layout.centerClockFallback {
                ClosedClock()
            }
        }
    }

    private func hasRightZone(_ layout: BalancedGlanceLayout) -> Bool {
        let isMusicCenter: Bool = if case .music = layout.center { true } else { false }
        return layout.secondary != .none || isMusicCenter || (layout.showRightClock && !layout.centerClockFallback)
    }

    // MARK: - Input Mapping

    private var glanceInput: BalancedGlanceInput {
        BalancedGlanceInput(
            closedCompanion: model.closedCompanion,
            closedClock: model.closedClock,
            showMusic: model.showMusic,
            showCalendar: agenda.showCalendar && agenda.eventsAccess == .granted,
            filesEnabled: !model.pagesOff.contains(.files),
            pendingRequestsCount: claude.requests.count,
            pendingRequestTitle: pendingRequestLabel(claude.requests.first),
            headphonesName: system.headphones,
            workingAgentLabel: workingAgentLabel(claude.sessions),
            focusPhase: focusSnapshot,
            nowPlayingTitle: nowPlayingLabel,
            upcomingEventLabel: upcomingEventLabel,
            isDraggingFiles: model.fileDrag,
            shelfCount: shelf.entries.count
        )
    }

    private func pendingRequestLabel(_ request: ClaudeRequest?) -> String? {
        guard let request else { return nil }
        switch request.kind {
        case .permission(let tool, _):
            return "\(request.app.label) · Allow \(tool)?"
        case .question:
            return "\(request.app.label) · Question"
        }
    }

    private func workingAgentLabel(_ sessions: [ClaudeSession]) -> String? {
        let working = sessions.filter { $0.state == .working || $0.state == .compacting }
        guard !working.isEmpty else { return nil }
        if working.count == 1, let first = working.first {
            let source: String = switch first.source {
            case .codex, .codexCLI: "Codex"
            case .antigravity: "Antigravity"
            default: "Claude"
            }
            return source
        }
        return "\(working.count) agents"
    }

    private var focusSnapshot: FocusPhaseSnapshot {
        switch focus.phase {
        case .running:
            .running(secondsRemaining: Int(ceil(focus.remaining)), progress: focus.progress)
        case .paused:
            .paused(secondsRemaining: Int(ceil(focus.remaining)), progress: focus.progress)
        case .idle, .finished:
            .idle
        }
    }

    private var nowPlayingLabel: String? {
        guard nowPlaying.isPlaying, let current = nowPlaying.current else { return nil }
        return current.title.isEmpty ? current.artist : current.title
    }

    private var upcomingEventLabel: String? {
        guard agenda.eventsAccess == .granted && agenda.showCalendar else { return nil }
        let now = Date()
        let events = Agenda.visible(agenda.events, hidden: agenda.hidden).filter { $0.kind == .event }
        guard let next = Agenda.nextToday(events, now: now),
              next.start.timeIntervalSince(now) <= 3600 else { return nil }
        return "\(next.displayTitle) \(Agenda.until(next, now: now))"
    }

    private func centerIdentity(_ center: BalancedGlanceCenter) -> String {
        switch center {
        case .pendingRequest: "pending"
        case .headphones: "headphones"
        case .aiWorking: "aiWorking"
        case .focus: "focus"
        case .music: "music"
        case .calendar: "calendar"
        case .fileDrop: "fileDrop"
        case .shelf: "shelf"
        case .idle: "idle"
        }
    }
}

/// Subtle working indicator dot for AI activity in the Balanced Glance bar; static when Reduce Motion is enabled.
private struct WorkingIndicatorDot: View {
    let color: Color
    let reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: reduceMotion)) { context in
            let wave = reduceMotion ? 1.0 : (0.55 + 0.45 * (1 - cos(context.date.timeIntervalSinceReferenceDate * 2 * .pi / 1.4)) / 2)
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .opacity(wave)
        }
    }
}
