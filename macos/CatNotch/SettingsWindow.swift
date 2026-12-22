import AppKit
import ServiceManagement
import SwiftUI
import CatNotchCore
import os

private let loginLogger = Logger(subsystem: "com.thecharydev.catnotch", category: "login")

/// The one line of how a reading is got, with the whole list under a disclosure.
private struct SourceNote: View {
    let source: DataSource
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(source.summary).font(.caption).foregroundStyle(.secondary)
        // Not a DisclosureGroup: its label only toggles from the arrow.
        Button { withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) { open.toggle() } } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).font(.caption2.weight(.semibold))
                Text("How CatNotch gets this")
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .font(.caption)
        if open {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(source.lines, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .transition(.opacity)
        }
    }
}

extension Notification.Name {
    /// Posted by the Notch's dock gear; the app delegate shows the Settings window.
    static let openSettings = Notification.Name("CatNotch.openSettings")
}

/// The one Settings window. Later features add their own controls to `SettingsView`.
@MainActor
final class SettingsWindow {
    private let window: NSWindow
    /// Bottom of the open Notch on the pointer's display, so the window opens below it.
    var notchBottom: () -> CGFloat? = { nil }

    init(store: CatNotchStore, focus: FocusModel, agenda: AgendaModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel) {
        window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store, focus: focus, agenda: agenda, usage: usage, claude: claude, update: update)))
        window.title = "CatNotch Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false // closing hides it; the shortcut shows the same window again
        // The app is an accessory (no Dock icon, no menu bar); show both while this window is open, like the Electron app.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { _ = NSApp.setActivationPolicy(.accessory) }
        }
    }

    /// App, File (⌘W), and Edit (⌘Z/⇧⌘Z/⌘X/⌘C/⌘V/⌘A) menus so standard macOS shortcuts work in TextFields and Settings.
    static func installMainMenu() {
        guard NSApp.mainMenu == nil else { return }
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = SettingsWindow.self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit CatNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    @objc private static func openSettingsFromMenu() {
        NotificationCenter.default.post(name: .openSettings, object: nil)
    }

    /// Opens it, or brings the open one to the front.
    func show() {
        Self.installMainMenu()
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !window.isVisible { window.layoutIfNeeded(); placeBelowNotch() } // after the content has its size, or it places the wrong size
        window.makeKeyAndOrderFront(nil)
        NSApp.activate() // the app has no Dock icon, so it is never active by itself
    }

    /// Centered across the screen under the pointer, its top just below the open Notch (or the menu bar).
    private func placeBelowNotch() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return window.center() }
        let area = screen.visibleFrame, size = window.frame.size
        let top = min(area.maxY, notchBottom() ?? area.maxY) - 8
        window.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: max(area.minY, top - size.height)))
    }
}

/// The Settings window's sections, listed on the left like System Settings.
private enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, companion, focus, calendar, usage
    var id: Self { self }
    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .companion: "Companion"
        case .focus: "Focus timer"
        case .calendar: "Calendar"
        case .usage: "AI apps"
        }
    }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .companion: "pawprint"
        case .focus: "timer"
        case .calendar: "calendar"
        case .usage: "gauge.with.needle"
        }
    }
}

/// A note title with a small dot in front, tied to the text's first line.
private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 4)).foregroundStyle(.secondary)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SettingsView: View {
    let store: CatNotchStore
    let focus: FocusModel
    let agenda: AgendaModel
    let usage: UsageModel
    let claude: ClaudeModel
    let update: UpdateModel
    @State private var section = SettingsSection.general
    @State private var selection: DisplaySelection
    @State private var style: NotchStyle
    @State private var updateFrequency: UpdateFrequency
    @State private var flavor: Flavor
    @State private var tint: NotchTint
    @State private var coat: String?
    @State private var photo: FileRef?
    @State private var character: CompanionCharacter
    @State private var look: Bool
    @State private var sleeps: Bool
    @State private var reacts: Bool
    @State private var ambient: Bool
    @State private var showAvatar: Bool
    @State private var showMusic: Bool
    @State private var showDesk: Bool
    @State private var showReminders: Bool
    @State private var showFiles: Bool
    @State private var showClaude: Bool
    @State private var closedClock: Bool
    @State private var closedCompanion: Bool
    @State private var hideFullscreen: Bool
    @State private var externalBarLayout: ExternalBarLayout
    @State private var externalBarWidth: Double
    @State private var agentNotificationDisplay: AgentNotificationDisplay
    @State private var independentDisplayInteraction: Bool
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var screens = NSScreen.screens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: CatNotchStore, focus: FocusModel, agenda: AgendaModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel) {
        self.store = store
        self.focus = focus
        self.agenda = agenda
        self.usage = usage
        self.claude = claude
        self.update = update
        _selection = State(initialValue: store.data.displaySelection)
        _style = State(initialValue: store.data.notchStyle)
        _updateFrequency = State(initialValue: store.data.updateFrequency)
        _flavor = State(initialValue: store.data.notchFlavor)
        _tint = State(initialValue: store.data.notchTint)
        _coat = State(initialValue: store.data.catAccent)
        _photo = State(initialValue: store.data.photo)
        _character = State(initialValue: store.data.avatar)
        _look = State(initialValue: store.data.companionLook)
        _sleeps = State(initialValue: store.data.companionSleepOn)
        _reacts = State(initialValue: store.data.companionReact)
        _ambient = State(initialValue: store.data.ambientVideo)
        _showAvatar = State(initialValue: store.data.showAvatar)
        _showMusic = State(initialValue: store.data.showMusic)
        _showDesk = State(initialValue: store.data.showDesk)
        _showReminders = State(initialValue: store.data.showReminders)
        _showFiles = State(initialValue: store.data.showFiles)
        _showClaude = State(initialValue: store.data.showClaude)
        _closedClock = State(initialValue: store.data.closedClock)
        _closedCompanion = State(initialValue: store.data.closedCompanion)
        _hideFullscreen = State(initialValue: store.data.hideOnFullscreen)
        _externalBarLayout = State(initialValue: store.data.externalBarLayout)
        _externalBarWidth = State(initialValue: store.data.externalBarWidth)
        _agentNotificationDisplay = State(initialValue: store.data.agentNotificationDisplay)
        _independentDisplayInteraction = State(initialValue: store.data.independentDisplayInteraction)
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(SettingsSection.allCases, selection: $section) { item in
                    Label(item.title, systemImage: item.icon).tag(item)
                }
                .listStyle(.sidebar)
                // The project's GitHub, at the foot of the sidebar whatever the section.
                GitHubLinkButton {
                    NSWorkspace.shared.open(URL(string: "https://github.com/thecharydev/catnotch")!)
                }
            }
            .frame(width: 190)
            Form {
                switch section {
                case .general: generalSection
                case .appearance: appearanceSection
                case .companion: companionSection
                case .focus: focusSection
                case .calendar: calendarSection
                case .usage: usageSection
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 700, height: 520)
        // Displays may come and go while the window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            opensAtLogin = SMAppService.mainApp.status == .enabled // changed in System Settings meanwhile
        }
        .onReceive(NotificationCenter.default.publisher(for: .openSettings)) { note in
            if (note.object as? String) == "general" { section = .general }
        }
        .task {
            let stop = store.observe { next in
                MainActor.assumeIsolated { syncFromStore(next) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            stop()
        }
    }

    private func syncFromStore(_ data: StoreData) {
        selection = data.displaySelection
        style = data.notchStyle
        updateFrequency = data.updateFrequency
        flavor = data.notchFlavor
        tint = data.notchTint
        coat = data.catAccent
        photo = data.photo
        character = data.avatar
        look = data.companionLook
        sleeps = data.companionSleepOn
        reacts = data.companionReact
        ambient = data.ambientVideo
        showAvatar = data.showAvatar
        showMusic = data.showMusic
        showDesk = data.showDesk
        showReminders = data.showReminders
        showFiles = data.showFiles
        showClaude = data.showClaude
        closedClock = data.closedClock
        closedCompanion = data.closedCompanion
        hideFullscreen = data.hideOnFullscreen
        externalBarLayout = data.externalBarLayout
        externalBarWidth = data.externalBarWidth
        agentNotificationDisplay = data.agentNotificationDisplay
        independentDisplayInteraction = data.independentDisplayInteraction
    }

    /// Combined Update section: version/status/progress row, frequency picker, and inline What's new details.
    @ViewBuilder private var updateSection: some View {
        Section {
            LabeledContent("CatNotch \(update.version)") {
                if update.isProgressVisible {
                    updateProgressView
                } else {
                    HStack {
                        if !updateStatus.isEmpty {
                            Text(updateStatus).foregroundStyle(.secondary)
                        }
                        if update.isInstalled {
                            Button("Restart now") { update.restart() }.buttonStyle(.borderedProminent)
                        } else if case .available(let version) = update.state {
                            Button("Update to \(version)") { Task { await update.install() } }.buttonStyle(.borderedProminent)
                        } else if update.state == .failed {
                            Button("Try again") { Task { await update.install() } }
                        } else {
                            Button("Check for updates") { Task { await update.check() } }.disabled(update.busy)
                        }
                    }
                }
            }
            Picker("Check automatically", selection: Binding(get: { updateFrequency }, set: { choice in updateFrequency = choice; store.update { $0.updateFrequency = choice } })) {
                ForEach(UpdateFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if let page = update.whatsNew, update.canToggleWhatsNew {
                HStack(spacing: 8) {
                    Text("CatNotch \(page.version)").font(.subheadline.weight(.medium))
                    levelBadge(page.level)
                    Spacer()
                    Button(update.isWhatsNewExpanded ? "Hide" : "What's new") {
                        withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) { update.toggleWhatsNew() }
                    }
                }
            }
            if let page = update.whatsNew, update.showWhatsNewCard {
                VStack(alignment: .leading, spacing: 8) {
                    if page.titles.isEmpty {
                        Text("The release notes are on GitHub.").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(page.titles.prefix(8).enumerated()), id: \.offset) { _, title in
                            Label(title, systemImage: "circle.fill").labelStyle(BulletLabel())
                        }
                    }
                    Button("View on GitHub") {
                        let releases = UpdateModel.releases
                        NSWorkspace.shared.open(URL(string: page.titles.isEmpty ? releases : "\(releases)/tag/\(page.version)")!)
                    }
                    .padding(.top, 2)
                }
                .padding(.vertical, 4)
                .transition(.opacity)
            }
        } header: {
            Text("Update")
        } footer: {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let last = UpdateSchedule.lastCheckedText(update.lastChecked)
                if let next = UpdateSchedule.nextCheckText(
                    update.nextScheduledCheck,
                    now: context.date,
                    state: update.state,
                    frequency: updateFrequency
                ) {
                    Text("\(last)  ·  \(next)")
                } else {
                    Text(last)
                }
            }
        }
    }

    private func levelBadge(_ level: UpdateLevel) -> some View {
        let tint: Color = switch level {
        case .critical: .red
        case .bugFix: .orange
        case .info: .blue
        }
        return Text(level.label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    @ViewBuilder private var generalSection: some View {
        updateSection
        Section("General") {
            Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: { setLogin($0) }))
            Picker("Show the Notch on", selection: Binding(get: { shown }, set: { choice in selection = choice; store.update { $0.displaySelection = choice } })) {
                Text("Primary display").tag(DisplaySelection.primary)
                Text("All displays").tag(DisplaySelection.all)
                ForEach(screens, id: \.self) { screen in
                    if let id = screen.displayID { Text(screen.localizedName).tag(DisplaySelection.chosen(id)) }
                }
            }
            Text("Notched MacBooks hug the camera cutout; external monitors use Balanced Glance or Compact Pill.").font(.caption).foregroundStyle(.secondary)
            Toggle("Hide in fullscreen", isOn: Binding(get: { hideFullscreen }, set: { on in hideFullscreen = on; store.update { $0.hideOnFullscreen = on } }))
            Text("Videos, games and other fullscreen apps.").font(.caption).foregroundStyle(.secondary)
        }
        Section("Notch pages") {
            sectionToggle("Focus & tasks", $showDesk) { $0.showDesk = $1 }
            Toggle("Calendar", isOn: Binding(get: { agenda.showCalendar }, set: { on in store.update { $0.showCalendar = on } }))
            sectionToggle("Reminders", $showReminders) { $0.showReminders = $1 }
            sectionToggle("Files", $showFiles) { $0.showFiles = $1 }
            sectionToggle("AI sessions", $showClaude) { $0.showClaude = $1 }
        }
        Section("Now Playing") {
            sectionToggle("Show Now Playing", $showMusic) { $0.showMusic = $1 }
            Text("Shows the active track on Home and in the closed Notch.").font(.caption).foregroundStyle(.secondary)
        }
        closedSection
        Section { Button("Quit CatNotch") { NSApp.terminate(nil) } }
    }

    /// A switch for one Notch section, kept in a local copy so it answers at once.
    private func sectionToggle(_ title: String, _ value: Binding<Bool>, save: @escaping (inout StoreData, Bool) -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { value.wrappedValue }, set: { on in value.wrappedValue = on; store.update { save(&$0, on) } }))
    }


    @ViewBuilder private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Style", selection: Binding(get: { style }, set: { choice in style = choice; store.update { $0.notchStyle = choice } })) {
                ForEach(NotchStyle.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            // A new flavour drops the custom background and accent, as in the Electron app.
            Picker("Flavour", selection: Binding(get: { flavor }, set: { choice in
                flavor = choice; tint.fill = nil; tint.rim = nil
                store.update { $0.notchFlavor = choice; $0.notchColor = nil; $0.notchAccent = nil }
            })) {
                ForEach(Flavor.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            ColorPicker("Background", selection: colorBinding(get: { tint.fill ?? flavor.base }) { hex in tint.fill = hex; store.update { $0.notchColor = hex } }, supportsOpacity: false)
            LabeledContent("Accent") {
                HStack(spacing: 6) {
                    NoSwatchButton(chosen: tint.rim == nil) { tint.rim = nil; store.update { $0.notchAccent = nil } }
                    ForEach(flavor.accents, id: \.name) { accent in swatch(accent.name, accent.hex, chosen: tint.rim == accent.hex) { tint.rim = accent.hex; store.update { $0.notchAccent = accent.hex } } }
                    ColorPicker("Custom accent", selection: colorBinding(get: { tint.rim ?? flavor.mauve }) { hex in tint.rim = hex; store.update { $0.notchAccent = hex } }, supportsOpacity: false).labelsHidden()
                }
            }
            LabeledContent("Opacity") {
                HStack {
                    Slider(value: Binding(get: { tint.opacity }, set: { value in tint.opacity = value; store.update { $0.notchOpacity = value } }), in: 0.2...1, step: 0.05).frame(width: 140)
                    Text("\(Int((tint.opacity * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                }
            }
            Text("Background and opacity colour the Transparent and Glass styles; Black stays black. The accent is a thin line along the sides and bottom.").font(.caption).foregroundStyle(.secondary)
            Toggle("Ambient glow", isOn: Binding(get: { ambient }, set: { on in ambient = on; store.update { $0.ambientVideo = on } }))
            Text("A soft video light on Home while music plays, in the companion's colour.").font(.caption).foregroundStyle(.secondary)
            Toggle("Show companion in closed Notch", isOn: Binding(get: { closedCompanion }, set: { on in closedCompanion = on; store.update { $0.closedCompanion = on } }))
            Text("Shows your companion on the left of the closed Notch. On notched MacBooks and Compact Pill, music, headphones or focus take its place.").font(.caption).foregroundStyle(.secondary)
            Text("Hold ⌘ and drag tiles on Home to reorder them.").font(.caption).foregroundStyle(.secondary)
        }
    }


    @ViewBuilder private var closedSection: some View {
        Section("Closed Notch") {
            Picker("External display layout", selection: Binding(
                get: { externalBarLayout },
                set: { layout in externalBarLayout = layout; store.update { $0.externalBarLayout = layout } }
            )) {
                Text("Balanced Glance").tag(ExternalBarLayout.balancedGlance)
                Text("Compact Pill").tag(ExternalBarLayout.compactPill)
            }
            if externalBarLayout == .balancedGlance {
                LabeledContent("External display width") {
                    HStack {
                        Slider(
                            value: Binding(
                                get: { externalBarWidth },
                                set: { width in externalBarWidth = width; store.update { $0.externalBarWidth = width } }
                            ),
                            in: 200...280,
                            step: 10
                        )
                        .frame(width: 140)
                        .accessibilityLabel("External display width")
                        Text("\(Int(externalBarWidth.rounded())) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }
                Text("Adapts automatically to narrow displays.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Show the time", isOn: Binding(get: { closedClock }, set: { on in closedClock = on; store.update { $0.closedClock = on } }))
            Text("On notched MacBooks and Compact Pill, music, headphones or focus can take its place.").font(.caption).foregroundStyle(.secondary)
        }
    }


    @ViewBuilder private var focusSection: some View {
        Section("Focus timer") {
            Picker("Session length", selection: Binding(get: { focus.minutes }, set: { focus.setMinutes($0) })) {
                ForEach(FocusLength.options(including: focus.minutes), id: \.self) { Text(FocusLength.format($0)).tag($0) }
            }
            LabeledContent(focus.phase.title) {
                HStack {
                    if focus.phase != .idle && focus.phase != .finished {
                        Text(FocusLength.clock(seconds: focus.remaining)).monospacedDigit()
                    }
                    Button(focus.phase.action, action: focus.toggle)
                    Button("Reset", action: focus.reset).disabled(focus.phase == .idle)
                }
            }
        }
    }


    @ViewBuilder private var companionSection: some View {
        Section("Companion") {
            sectionToggle("Show on Home", $showAvatar) { $0.showAvatar = $1 }
            LabeledContent("Character") {
                HStack(spacing: 2) {
                    ForEach(CompanionCharacter.allCases.filter { $0 != .photo }, id: \.self) { character in
                        characterButton(character) { CompanionStill(character: character, flavor: flavor, coat: coat.map(flavor.accent(named:)), size: 22) }
                    }
                    // The photo: the first click (or a click while it is chosen) asks for the picture.
                    characterButton(.photo) {
                        if let image = CompanionTile.thumbnail(photo) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(Circle())
                        } else {
                            Image(systemName: "photo.badge.plus").font(.system(size: 14))
                        }
                    }
                }
            }
            if character == .catppuccin {
                LabeledContent("Coat") {
                    HStack(spacing: 6) {
                        ForEach(flavor.accents, id: \.name) { accent in
                            swatch(accent.name, accent.hex, chosen: (coat ?? "Mauve") == accent.name) { coat = accent.name; store.update { $0.catAccent = accent.name } }
                        }
                    }
                }
            }
            if photo != nil {
                LabeledContent("Your photo") { Button("Remove") { removePhoto() } }
            }
            Toggle("Look around", isOn: Binding(get: { look }, set: { on in look = on; store.update { $0.companionLook = on } }))
            Text("It turns its head and eyes on its own and follows the pointer.").font(.caption).foregroundStyle(.secondary)
            Toggle("Sleep at night", isOn: Binding(get: { sleeps }, set: { on in sleeps = on; store.update { $0.companionSleepOn = on } }))
            Text("It sleeps from 23:00 to 06:00.").font(.caption).foregroundStyle(.secondary)
            Toggle("React to events", isOn: Binding(get: { reacts }, set: { on in reacts = on; store.update { $0.companionReact = on } }))
            Text("It perks up on a new track, a finished task or a timer.").font(.caption).foregroundStyle(.secondary)
        }
    }


    @ViewBuilder private var calendarSection: some View {
        Section("Calendar") {
            // Calendars are only listed once the Calendar view has been allowed; Settings never asks.
            if agenda.calendars.isEmpty {
                Text("Open Calendar in the Notch to grant access and choose which calendars appear.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(agenda.calendars) { calendar in
                    Toggle(isOn: Binding(get: { !agenda.hidden.contains(calendar.id) }, set: { store.setCalendar(calendar.id, shown: $0) })) {
                        Label {
                            Text(calendar.title)
                            if !calendar.account.isEmpty { Text(calendar.account).foregroundStyle(.secondary) }
                        } icon: { Image(systemName: "circle.fill").foregroundStyle(Color(hex: calendar.color)) }
                    }
                }
            }
        }
    }


    @ViewBuilder private var usageSection: some View {
        Section {
            Picker("Usage style", selection: Binding(get: { usage.rings }, set: { usage.rings = $0 })) {
                Text("Rings").tag(true)
                Text("Orbs").tag(false)
            }
            .pickerStyle(.segmented)
        }
        Section("Notifications") {
            Picker("Completion notifications", selection: Binding(
                get: { store.data.claudeHooks.completionMode },
                set: { mode in store.update { $0.claudeHooks.completionMode = mode } }
            )) {
                ForEach(AgentCompletionNotificationMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            Text("Smart groups sub-agent completions quietly and highlights main session completions.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        appSection("Claude", .claude, .claude, prompts: "Show Claude Code prompts on the Notch", sound: "Sound when Claude finishes")
        appSection("Antigravity", .antigravity, .antigravity, prompts: "Show Antigravity approvals on the Notch", sound: "Sound when Antigravity finishes",
                   note: "Reopen Antigravity after switching this on, so it loads the hook.")
        appSection("Codex", .codex, .codex, prompts: "Show Codex sessions, approvals and questions on the Notch", sound: "Sound when Codex finishes",
                   note: "New hooks need review in Codex. Open Settings › Hooks and trust CatNotch’s hooks. In the Codex CLI, use /hooks.")
        if let problem = claude.problem { Section { Text(problem).font(.caption).foregroundStyle(.red) } }
        Section("Multi-display") {
            Picker("Show agent prompts on", selection: Binding(
                get: { agentNotificationDisplay },
                set: { mode in agentNotificationDisplay = mode; store.update { $0.agentNotificationDisplay = mode } }
            )) {
                Text("Active display").tag(AgentNotificationDisplay.activeDisplay)
                Text("Primary display").tag(AgentNotificationDisplay.primaryDisplay)
                Text("All displays").tag(AgentNotificationDisplay.allDisplays)
            }
            Toggle("Independent display interaction", isOn: Binding(
                get: { independentDisplayInteraction },
                set: { on in independentDisplayInteraction = on; store.update { $0.independentDisplayInteraction = on } }
            ))
            Text("Hovering, expanding and typing on one Notch stays independent of other displays.").font(.caption).foregroundStyle(.secondary)
        }
        Section {
            SourceNote(source: .aiUsage)
            SourceNote(source: .claude)
        }
    }

    /// One app: its usage card on Home, its prompts on the Notch, and their sound.
    @ViewBuilder private func appSection(_ title: String, _ provider: LimitsProvider, _ app: AIApp, prompts: String, sound: String, note: String? = nil) -> some View {
        Section(title) {
            Toggle("Show usage on Home", isOn: Binding(get: { usage.masterOn && usage.shows(provider) }, set: { on in
                if on && !usage.masterOn {
                    for other in LimitsProvider.allCases where other != provider {
                        usage.setShows(other, false)
                    }
                }
                usage.setShows(provider, on)
                if on { usage.setAvailable(true) } // asks for consent again after a "Not now"
            }))
            Toggle(prompts, isOn: Binding(get: { claude.isOn(app) }, set: { claude.setPrompts(app, $0) }))
            if claude.isOn(app) {
                Picker(sound, selection: Binding(get: { claude.sound(app) ?? "" }, set: { claude.setSound(app, $0.isEmpty ? nil : $0) })) {
                    Text("None").tag("")
                    ForEach(ClaudeSounds.all, id: \.self) { Text($0).tag($0) }
                }
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                if app == .codex {
                    if claude.codexNeedsTrust {
                        Text("CatNotch added new Codex hooks. Trust them in Codex, or Codex keeps skipping them.").font(.caption).foregroundStyle(.orange)
                    }
                    Button("Open Codex to review hooks") { claude.openCodexForHookReview() }
                }
            }
        }
    }

    @ViewBuilder private var updateProgressView: some View {
        if case .downloading(let percent) = update.state {
            if let percent {
                HStack(spacing: 8) {
                    ProgressView(value: Double(percent), total: 100)
                        .progressViewStyle(.linear)
                        .frame(width: 140)
                    Text("Downloading \(percent)%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            } else {
                indeterminateProgress("Downloading…")
            }
        } else if update.state == .installing {
            indeterminateProgress("Installing…")
        }
    }

    private func indeterminateProgress(_ label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(label).foregroundStyle(.secondary)
        }
    }

    private var updateStatus: String {
        switch update.state {
        case .idle: ""
        case .checking: "Checking for updates…"
        case .upToDate: "Up to date"
        case .available: "A new version is out"
        case .downloading(let percent): percent.map { "Downloading \($0)%" } ?? "Downloading…"
        case .installing: "Installing…"
        case .installed(let version): "\(version) installed. Restart to use it"
        case .unwritable: "Move CatNotch to Applications to update it"
        case .checkFailed: "Couldn't check for updates"
        case .failed: "Update failed"
        }
    }

    /// An unplugged chosen display shows as the primary, which is what the Notch does with it.
    private var shown: DisplaySelection {
        if case .chosen(let id) = selection, !screens.contains(where: { $0.displayID == id }) { return .primary }
        return selection
    }

    /// A round colour button, ringed when chosen.
    private func swatch(_ name: String, _ hex: UInt32, chosen: Bool, action: @escaping () -> Void) -> some View {
        SwatchButton(name: name, hex: hex, chosen: chosen, action: action)
    }

    /// A SwiftUI colour picker over a 0xRRGGBB value.
    private func colorBinding(get: @escaping () -> UInt32, set: @escaping (UInt32) -> Void) -> Binding<Color> {
        Binding(get: { Color(hex: get()) }, set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            func byte(_ v: CGFloat) -> UInt32 { UInt32((v * 255).rounded()) }
            set(byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent))
        })
    }

    /// One round button of the character picker, ringed when it is the chosen one.
    private func characterButton<Content: View>(_ item: CompanionCharacter, @ViewBuilder content: () -> Content) -> some View {
        CharacterPickerButton(
            chosen: character == item,
            helpText: item == .photo ? (photo == nil ? "Use your own photo" : "Your photo. Click again to change it") : item.label,
            accessibilityLabel: item == .photo ? "Your photo" : item.label,
            action: {
                if item == .photo, photo == nil || character == .photo { guard choosePhoto() else { return } }
                withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                    character = item
                }
                store.update { $0.avatar = item }
            },
            content: content()
        )
    }

    /// Asks for a picture. False when none was chosen.
    private func choosePhoto() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        store.setPhoto(url)
        photo = store.data.photo
        return true
    }

    /// Removing the photo while it is the companion hands the tile back to the ghost.
    private func removePhoto() {
        store.update { $0.photo = nil; if $0.avatar == .photo { $0.avatar = .ghost } }
        photo = nil
        if character == .photo { character = .ghost }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginLogger.error("Could not turn open at login \(on ? "on" : "off", privacy: .public) (code: \((error as NSError).code, privacy: .public))")
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct NoSwatchButton: View {
    let chosen: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(.primary.opacity(0.06))
                .frame(width: 16, height: 16)
                .overlay(
                    Image(systemName: "slash.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                )
                .overlay(Circle().strokeBorder(.primary.opacity(chosen ? 0.9 : (hovering ? 0.45 : 0.15)), lineWidth: chosen ? 2 : 1))
        }
        .buttonStyle(SettingsPickerButtonStyle(hoverScale: 1.08, pressScale: 0.92, hovering: hovering, reduceMotion: reduceMotion))
        .onHover { hovering = $0 }
        .help("None")
        .accessibilityLabel("No accent")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct SwatchButton: View {
    let name: String
    let hex: UInt32
    let chosen: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Circle().fill(Color(hex: hex)).frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(.primary.opacity(chosen ? 0.9 : (hovering ? 0.45 : 0.15)), lineWidth: chosen ? 2 : 1))
        }
        .buttonStyle(SettingsPickerButtonStyle(hoverScale: 1.08, pressScale: 0.92, hovering: hovering, reduceMotion: reduceMotion))
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct CharacterPickerButton<Content: View>: View {
    let chosen: Bool
    let helpText: String
    let accessibilityLabel: String
    let action: () -> Void
    let content: Content
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            content
                .opacity(chosen ? 1 : (hovering ? 0.85 : 0.55))
                .frame(width: 28, height: 28)
                .background {
                    if chosen {
                        Circle().fill(.primary.opacity(hovering ? 0.18 : 0.14))
                    } else if hovering {
                        Circle().fill(.primary.opacity(0.07))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(SettingsPickerButtonStyle(hoverScale: 1.05, pressScale: 0.94, hovering: hovering, reduceMotion: reduceMotion))
        .onHover { hovering = $0 }
        .help(helpText)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

private struct SettingsPickerButtonStyle: ButtonStyle {
    let hoverScale: CGFloat
    let pressScale: CGFloat
    let hovering: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? pressScale : (hovering ? hoverScale : 1)))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
            .pointerCursor()
    }
}

private struct GitHubLinkButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label {
                Text("GitHub").underline(hovering)
            } icon: {
                Image("GitHubMark").renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
            }
            .foregroundStyle(hovering ? .primary : .secondary)
            .padding(.horizontal, 24).padding(.top, 12).padding(.bottom, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(GitHubLinkStyle(hovering: hovering))
        .onHover { hovering = $0 }
        .help("CatNotch on GitHub")
    }

    private struct GitHubLinkStyle: ButtonStyle {
        let hovering: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.98 : 1)
                .opacity(configuration.isPressed ? 0.75 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
                .pointerCursor()
        }
    }
}
