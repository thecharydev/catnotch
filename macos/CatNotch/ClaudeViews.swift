import AppKit
import SwiftUI
import CatNotchCore

private let waitingColor = Color(red: 0.98, green: 0.75, blue: 0.14) // amber #fbbf24: waiting for you

extension ClaudeRequest {
    /// The height of the strip for this request, which the Notch is sized from. `open` is the hovered state:
    /// a permission shows its whole command, a question its card (the Electron `claudeStripHeight`).
    func stripHeight(open: Bool) -> CGFloat {
        switch kind {
        case .permission: NotchLayout.claudePermission + (open ? NotchLayout.claudeCommandGrow : 0)
        case .question(let questions): open && app != .codex ? NotchLayout.claudeCard(questions) : NotchLayout.claudeQuestion
        }
    }
}

/// Completion banner for parent sessions and sub-agents. Hovering pauses its auto-dismiss timer.
struct ClaudeFinishedBanner: View {
    let banner: AgentCompletionBanner
    var claude: ClaudeModel
    var displayID: UInt32 = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var iconColor: Color {
        switch banner.accent {
        case .success: Color(red: 0.22, green: 0.80, blue: 0.45)
        case .muted: .white.opacity(0.45)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(banner.accent == .muted ? .white.opacity(0.85) : .white)
                    .lineLimit(1)
                if let subtitle = banner.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(banner.providerLabel)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(.white.opacity(0.1)))
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: NotchLayout.claudeFinished)
        .contentShape(Rectangle())
        .onHover { claude.holdFinished($0, displayID: displayID) }
        .onDisappear { claude.holdFinished(false, displayID: displayID) }
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: banner.title)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
        .accessibilityElement(children: .combine)
    }
}

/// A slow pulse on its own animation, so it is smooth between the 0.15 s ticks of the page clock.
private struct PulsingDot: View {
    let color: Color
    let still: Bool
    @State private var dim = false

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7).opacity(still || !dim ? 1 : 0.35)
            .onAppear { sync() }
            .onChange(of: still) { sync() }
    }

    private func sync() {
        if still {
            withAnimation(.easeOut(duration: 0.12)) { dim = false }
        } else {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
        }
    }
}

/// The Claude page: every live session and what it is doing (spec 0033, the Electron `ClaudeSessions`).
struct ClaudeSessionsPage: View {
    var claude: ClaudeModel
    let accent: Color

    static let badge: [ClaudeSource: String] = [.cli: "CLI", .vscode: "VS Code", .antigravity: "Antigravity", .codex: "Codex", .codexCLI: "Codex CLI"]
    private static let spinner = ["·", "✢", "✳", "∗", "✻", "✽"]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Only while the page is on screen does the clock run.
    @State private var visible = false

    private func label(_ state: ClaudeSession.State) -> String {
        switch state {
        case .working: "Working"
        case .compacting: "Compacting"
        case .idle: "Idle"
        case .waiting: "Needs your input"
        case .done: "Done"
        }
    }

    /// The state as a glyph (spec 0042): one clock, `tick` counts 0.15 s steps, drives every looping one. Reduce Motion: still.
    @ViewBuilder private func glyph(_ state: ClaudeSession.State, tick: Int) -> some View {
        switch state {
        case .working:
            Text(reduceMotion ? "✻" : Self.spinner[tick % Self.spinner.count]).font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
        case .compacting:
            Circle().fill(accent).frame(width: reduceMotion ? 6 : [9, 6, 3, 6][tick % 4], height: reduceMotion ? 6 : [9, 6, 3, 6][tick % 4]) // a dot being squeezed
        case .waiting:
            PulsingDot(color: waitingColor, still: reduceMotion)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(accent).transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
        case .idle:
            Circle().fill(.white.opacity(0.3)).frame(width: 6, height: 6)
        }
    }

    private func row(_ s: ClaudeSession, tick: Int) -> some View {
        SessionRow(
            session: s,
            accent: accent,
            badge: Self.badge[s.source],
            stateLabel: label(s.state),
            glyph: { AnyView(glyph(s.state, tick: tick)) },
            onFocus: { claude.focus(s.id) },
            onArchive: {
                withAnimation(NotchMotion.springList(reduceMotion: reduceMotion)) {
                    claude.archive(s.id)
                }
            }
        )
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
    }

    var body: some View {
        let sessions = claude.sessions
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "terminal").font(.system(size: 11, weight: .semibold))
                Text("AI sessions, \(sessions.count)").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(accent).frame(height: NotchLayout.claudeHeading, alignment: .top)
            if sessions.isEmpty {
                if !claude.isOn(.claude) && !claude.isOn(.antigravity) && !claude.isOn(.codex) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Turn on Claude, Antigravity, or Codex prompts in Settings › AI & Agents to see live sessions here.")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                        Button("Open Settings") {
                            NotificationCenter.default.post(name: .openSettings, object: SettingsSection.usage)
                        }
                        .buttonStyle(.tactile(.pill))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    }
                    .transition(.opacity)
                } else {
                    Text("No AI sessions yet. Start Claude Code in a terminal or VS Code, or a conversation in Antigravity or Codex.").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                        .transition(.opacity)
                }
            } else {
                // One clock for every row, stopped when the page is not showing or motion is off.
                TimelineView(.animation(minimumInterval: 0.15, paused: !visible || reduceMotion)) { timeline in
                    let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 0.15)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(sessions) { row($0, tick: tick) }
                        }
                        .animation(NotchMotion.springList(reduceMotion: reduceMotion), value: sessions.map(\.id))
                    }
                    .scrollIndicators(.never)
                }
            }
        }
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: sessions.isEmpty)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { visible = true }
        .onDisappear { visible = false; claude.markSeen() } // "Done" stays until you have looked at the list
    }
}

private struct SessionRow: View {
    let session: ClaudeSession
    let accent: Color
    let badge: String?
    let stateLabel: String
    let glyph: () -> AnyView
    let onFocus: () -> Void
    let onArchive: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onFocus) {
                HStack(spacing: 8) {
                    glyph()
                        .frame(width: 14, height: 14)
                        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: session.state)
                        .help(stateLabel).accessibilityLabel(stateLabel)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(session.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            if session.project != session.title {
                                Text(session.project).font(.system(size: 10)).foregroundStyle(.white.opacity(0.4)).lineLimit(1).fixedSize()
                            }
                        }
                        Text(session.activity.isEmpty ? (session.last.isEmpty ? "" : "You: \(session.last)") : session.activity)
                            .font(.system(size: 10)).foregroundStyle(.white.opacity(session.activity.isEmpty ? 0.45 : 0.6)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let badge {
                        Text(badge).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(.white.opacity(0.1)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.interactiveRow(cornerRadius: 6, baseOpacity: 0, hoverOpacity: 0))
            .help("Go to \(session.title)")

            Button(action: onFocus) {
                Image(systemName: "arrow.up.forward.app").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(hovering ? 0.85 : 0.55))
                    .frame(width: 22, height: 22).background(Circle().fill(.white.opacity(0.08))).contentShape(Circle())
            }
            .buttonStyle(.tactile(.icon)).help("Go to its window").accessibilityLabel("Go to its window")

            Button(action: onArchive) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(hovering ? 0.85 : 0.55))
                    .frame(width: 22, height: 22).background(Circle().fill(.white.opacity(0.08))).contentShape(Circle())
            }
            .buttonStyle(.tactile(.icon, destructive: true)).help("Hide until it has news").accessibilityLabel("Hide until it has news")
        }
        .padding(.horizontal, 6)
        .frame(height: NotchLayout.claudeRow)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(hovering ? 0.07 : 0)))
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: hovering)
        .onHover { hovering = $0 }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A Claude Code request on the Notch, laid out as the Electron strip (`ClaudeView.tsx`): a permission is a header, one
/// command line and Terminal, Deny, Allow; a question is a line with up to three chips. Hovering the text of a permission
/// opens its whole command, hovering a question opens the card with every option and a text box. Allow is the one
/// solid button. Only a click here answers; nothing is ever approved on its own. The pointer on the strip, or an
/// answer being typed or picked, pauses the 60 second timer.
struct ClaudeStrip: View {
    let request: ClaudeRequest
    /// How many are waiting, this one included.
    let count: Int
    let accent: Color
    var claude: ClaudeModel
    var displayID: UInt32 = 0
    @Binding var open: Bool
    @Binding var shut: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSource = false
    @State private var stepDirection: CGFloat = 1
    @FocusState private var typing: Bool
    @FocusState private var cardFocused: Bool // the card itself, so Enter lands even when no field or button has focus

    private var draft: ClaudeDraft { claude.draft(for: request.id) }
    private var step: Int { draft.step }
    private var picked: [String: [String]] { draft.picked }
    private var typed: [String: String] { draft.typed }
    private var isPermission: Bool { if case .permission = request.kind { true } else { false } }
    /// The timer waits while a box has focus, text is typed, or an option is picked.
    private var working: Bool { typing || typed.values.contains { !$0.trimmed.isEmpty } || picked.values.contains { !$0.isEmpty } }

    var body: some View {
        let height = request.stripHeight(open: open)
        Group {
            switch request.kind {
            case .permission(let tool, let text): permission(tool: tool, text: text)
            case .question(let questions):
                if request.app == .codex {
                    notice(questions[0])
                } else if open {
                    card(questions).transition(.opacity)
                } else {
                    strip(questions).transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .top)
        .clipped()
        .animation(NotchMotion.swap(reduceMotion: reduceMotion), value: open)
        .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: showSource)
        .background(PointerOver { on in
            claude.hold(request.id, on, .hover, displayID: displayID)
            if isPermission, !on { open = false } // leaving a permission folds the command; a question's card stays
            if !isPermission, on, !shut { open = true }
            if !isPermission, !on { shut = false }
        })
        .onAppear {
            if working { claude.hold(request.id, true, .typing, displayID: displayID) }
        }
        .onChange(of: working) { claude.hold(request.id, working, .typing, displayID: displayID) }
        .onDisappear {
            claude.hold(request.id, false, .hover, displayID: displayID)
            claude.hold(request.id, false, .typing, displayID: displayID)
        }
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -10)))
        .accessibilityElement(children: .contain)
    }

    // MARK: Pieces

    private var dot: some View { Circle().fill(waitingColor).frame(width: 6, height: 6).accessibilityHidden(true) }

    /// Which app asked, the same capsule the sessions page shows.
    private var sourceBadge: some View {
        Group {
            if let badge = claude.badge(of: request) {
                Text(badge).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(.white.opacity(0.1)))
            }
        }
    }

    private var countLabel: some View {
        Group { if count > 1 { Text("1 of \(count)").font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.6)) } }
    }

    private func icon(_ symbol: String, _ label: String, size: CGFloat = 26, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .frame(width: size, height: size).background(Circle().fill(.white.opacity(0.08))).contentShape(Circle())
        }
        .buttonStyle(.tactile(.icon)).help(label).accessibilityLabel(label)
    }

    private func pill(_ title: String, solid: Bool = false, destructive: Bool = false, inset: CGFloat = 16, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: solid ? .semibold : .medium)).lineLimit(1)
                .foregroundStyle(solid ? .black : .white.opacity(0.85))
                .padding(.horizontal, inset).frame(height: 26)
                .background(Capsule().fill(solid ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.10))))
                .contentShape(Capsule())
        }
        .buttonStyle(.tactile(.pill, destructive: destructive))
    }

    private var sourceLines: some View {
        ScrollView { SourceLines(source: .claude, size: 10).frame(maxWidth: .infinity, alignment: .leading) }.scrollIndicators(.never)
    }

    // MARK: Permission

    private func permission(tool: String, text: String) -> some View {
        VStack(spacing: 6) {
            // Only the text (header and command) opens it; hovering the buttons leaves it as it is.
            HStack(spacing: 8) {
                dot
                Text(tool).font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize().frame(maxWidth: 160, alignment: .leading)
                Text(request.project).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                sourceBadge
                countLabel
                SourceInfo(source: .claude, open: $showSource)
            }
            .frame(height: 20).contentShape(Rectangle())
            .onHover { if $0 { open = true } }

            if showSource {
                sourceLines.frame(maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                if open {
                    ScrollView {
                        Text(text).font(.system(size: 11, design: .monospaced)).lineSpacing(3).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .frame(height: 108).background(RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.4)))
                    .transition(.opacity)
                } else {
                    Button { open = true } label: {
                        Text(text.components(separatedBy: "\n")[0]).font(.system(size: 11, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).frame(height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.interactiveRow(cornerRadius: 8, baseOpacity: 0.4, hoverOpacity: 0.55, tint: .black))
                    .accessibilityLabel("Show the whole command")
                    .onHover { if $0 { open = true } }
                    .transition(.opacity)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if request.app != .antigravity { icon("terminal", request.app == .codex ? "Ask in Codex" : "Ask in terminal") { claude.answer(request.id, .pass) } }
                    pill(request.app == .antigravity ? "Decline" : "Deny", destructive: true) { claude.answer(request.id, .deny) }
                    if request.always { pill("Always allow") { claude.answer(request.id, .always) }.help("Allow, and don't ask again for this") }
                    pill(request.app == .antigravity ? "Approve once" : "Allow", solid: true) { claude.answer(request.id, .allow) }
                }
            }
        }
        .padding(.vertical, 6)
    }

    // MARK: Question strip

    /// One line and up to three chips (more than three: two, then "+N"). A tap on a chip answers at once. Several parts
    /// or a multiple choice open the card to answer.
    private func strip(_ questions: [ClaudeQuestion]) -> some View {
        let q = questions[0]
        let simple = questions.count == 1 && !q.multiSelect
        let chips = simple ? (q.options.count > 3 ? Array(q.options.prefix(2)) : q.options) : []
        let more = simple && q.options.count > 3 ? q.options.count - 2 : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                dot
                Text(request.project).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).fixedSize().frame(maxWidth: 70, alignment: .leading)
                Text(q.question).font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                sourceBadge
                countLabel
                SourceInfo(source: .claude, open: $showSource)
                icon("chevron.down", "Open the question") { shut = false; open = true }
            }
            if showSource {
                sourceLines
            } else {
                HStack(spacing: 6) {
                    ForEach(chips, id: \.label) { option in
                        pill(option.label, inset: 12) { claude.answer(request.id, .answers([q.question: [option.label]])) }
                            .frame(maxWidth: 130).help(option.description)
                    }
                    if more > 0 { pill("+\(more)", inset: 12) { shut = false; open = true }.accessibilityLabel("\(more) more options, open the question") }
                    if !simple { Text("Open to answer").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
                }
                .padding(.leading, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .onTapGesture { shut = false; open = true }
        .pointerCursor()
    }

    // MARK: Codex question

    /// A Codex question: shown, but answered in Codex, since its hooks cannot answer one (spec 0052).
    private func notice(_ q: ClaudeQuestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                dot
                Text(request.project).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1).fixedSize().frame(maxWidth: 70, alignment: .leading)
                Text(q.question).font(.system(size: 12, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(q.question)
                sourceBadge
                countLabel
            }
            HStack(spacing: 6) {
                Text(q.options.map(\.label).joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                pill("Answer in Codex", solid: true) { claude.answer(request.id, .pass) }
            }
            .padding(.leading, 14)
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    // MARK: Question card

    /// What this question sends: the ticked labels, then the typed words.
    private func answerOf(_ q: ClaudeQuestion) -> [String] {
        let words = (typed[q.question] ?? "").trimmed
        return (picked[q.question] ?? []) + (words.isEmpty ? [] : [words])
    }

    private func card(_ questions: [ClaudeQuestion]) -> some View {
        let part = min(step, questions.count - 1)
        let q = questions[part]
        let last = part == questions.count - 1
        let chosen = picked[q.question] ?? []
        let ready = !answerOf(q).isEmpty
        let allReady = questions.allSatisfy { !answerOf($0).isEmpty }
        let text = Binding(
            get: { typed[q.question] ?? "" },
            set: { value in
                claude.updateDraft(for: request.id) {
                    $0.typed[q.question] = String(value.prefix(2000))
                    if !q.multiSelect, !value.isEmpty { $0.picked[q.question] = [] } // one choice or typed words, not both
                }
            })
        let next = {
            guard ready else { return }
            if !last {
                stepDirection = 1
                withAnimation(NotchMotion.swap(reduceMotion: reduceMotion)) {
                    claude.updateDraft(for: request.id) { $0.step = part + 1 }
                }
            } else if allReady {
                send(questions)
            } // Enter moves on, or sends once Send is lit
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "terminal").font(.system(size: 11, weight: .semibold))
                Text(request.project).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                sourceBadge
                if count > 1 { Text("1 of \(count)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)) }
                Spacer(minLength: 0)
                SourceInfo(source: .claude, open: $showSource)
                icon("chevron.up", "Back to the strip", size: 22) { shut = true; open = false }
            }
            .foregroundStyle(accent)
            if showSource {
                sourceLines.frame(maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView {
                        (Text(q.question).font(.system(size: 13, weight: .semibold))
                         + Text(questions.count > 1 ? "  \(part + 1)/\(questions.count)" : "").font(.system(size: 10, weight: .medium)).foregroundColor(.white.opacity(0.6)))
                            .lineSpacing(2).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.automatic).frame(height: NotchLayout.claudeQuestionText(q))
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(q.options, id: \.label) { option in
                                let isChosen = chosen.contains(option.label)
                                Button {
                                    cardFocused = true // a plain button takes no focus on a click, which left Enter with nowhere to go
                                    claude.updateDraft(for: request.id) {
                                        if q.multiSelect {
                                            $0.picked[q.question] = isChosen ? chosen.filter { $0 != option.label } : chosen + [option.label]
                                        } else {
                                            $0.picked[q.question] = [option.label]
                                            $0.typed[q.question] = ""
                                        }
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(option.label).font(.system(size: 11, weight: .semibold))
                                        if !option.description.isEmpty { Text(option.description).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.leading) }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 4)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.interactiveRow(cornerRadius: 8, baseOpacity: isChosen ? 0.33 : 0.08, hoverOpacity: isChosen ? 0.45 : 0.14, tint: isChosen ? accent : .white))
                                .accessibilityAddTraits(isChosen ? .isSelected : [])
                            }
                        }
                    }
                    .scrollIndicators(.automatic).frame(height: NotchLayout.claudeOptionsHeight(q))
                    TextField("Or type your own answer", text: text).textFieldStyle(.plain).font(.system(size: 11)).focused($typing)
                        .onSubmit(next).accessibilityLabel("Your own answer")
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
                        .notchFocusBorder(focused: typing, accent: accent, cornerRadius: 8)
                }
                .id(part)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(x: 16 * stepDirection).combined(with: .opacity),
                    removal: .offset(x: -16 * stepDirection).combined(with: .opacity)
                ))
                HStack(spacing: 6) {
                    if part > 0 {
                        pill("Back") {
                            stepDirection = -1
                            withAnimation(NotchMotion.swap(reduceMotion: reduceMotion)) {
                                claude.updateDraft(for: request.id) { $0.step = part - 1 }
                            }
                        }
                    }
                    pill(last ? "Send" : "Next", solid: true) {
                        if last {
                            send(questions)
                        } else {
                            stepDirection = 1
                            withAnimation(NotchMotion.swap(reduceMotion: reduceMotion)) {
                                claude.updateDraft(for: request.id) { $0.step = part + 1 }
                            }
                        }
                    }
                    .overlay(Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 1.5).padding(-3).opacity(last && allReady ? 1 : 0)) // lit: Enter sends
                    .animation(.easeOut(duration: 0.15), value: last && allReady)
                    .opacity((last ? allReady : ready) ? 1 : 0.4).disabled(!(last ? allReady : ready))
                    Spacer(minLength: 0)
                    pill(request.app == .antigravity ? "Answer in Antigravity" : request.app == .codex ? "Answer in Codex" : "Answer in terminal") { claude.answer(request.id, .pass) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .focusable().focused($cardFocused).focusEffectDisabled()
        .onAppear { if NSApp.keyWindow is NSPanel { cardFocused = true } }
        .onChange(of: step) { if NSApp.keyWindow is NSPanel { cardFocused = true } } // a new part: Enter still moves on
        .onChange(of: typing) { if !typing, NSApp.keyWindow is NSPanel { cardFocused = true } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            if note.object is NSPanel, !typing { cardFocused = true }
        }
        // Enter moves on to the next part, or sends from the last (Send is ringed once every part has an answer).
        .onKeyPress(.return) {
            next()
            return .handled
        }
    }

    private func send(_ questions: [ClaudeQuestion]) {
        claude.answer(request.id, .answers(Dictionary(questions.map { ($0.question, answerOf($0)) }, uniquingKeysWith: { first, _ in first })))
    }
}
