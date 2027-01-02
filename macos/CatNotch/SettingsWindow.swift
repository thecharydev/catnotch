import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import CatNotchCore
import os

private let loginLogger = Logger(subsystem: "com.thecharydev.catnotch", category: "login")
private let catNotchGitHubURL = URL(string: "https://github.com/thecharydev/catnotch")!
private let settingsWindowSize = NSSize(width: 740, height: 540)

extension Notification.Name {
    /// Posted by the Notch's dock gear; the app delegate shows the Settings window.
    static let openSettings = Notification.Name("CatNotch.openSettings")
}

/// The page Settings should open on. Kept, not only announced, so the window's first opening sees it too.
@MainActor @Observable
final class SettingsRoute {
    var page: SettingsSection?
}

/// The one Settings window.
@MainActor
final class SettingsWindow {
    private let window: NSWindow
    private let route = SettingsRoute()
    /// Bottom of the open Notch on the pointer's display, so the window opens below it.
    var notchBottom: () -> CGFloat? = { nil }

    init(store: CatNotchStore, focus: FocusModel, agenda: AgendaModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel) {
        let rootView = SettingsView(store: store, focus: focus, agenda: agenda, usage: usage, claude: claude, update: update, route: route)
        window = NSWindow(contentViewController: NSHostingController(rootView: rootView))
        window.title = "CatNotch Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(settingsWindowSize)
        window.isReleasedWhenClosed = false // closing hides it; the shortcut shows the same window again
        // The app is an accessory (no Dock icon, no menu bar); show both while this window is open.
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

    /// Opens it, or brings the open one to the front, on `page` if given.
    func show(page: SettingsSection? = nil) {
        if let page { route.page = page }
        Self.installMainMenu()
        NSApp.setActivationPolicy(.regular)
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !window.isVisible { window.layoutIfNeeded(); placeBelowNotch() }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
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

// MARK: - Sidebar Navigation Model

private enum SettingsGroup: String, CaseIterable, Identifiable {
    case core, lookAndFeel, notchPages, integrations

    var id: Self { self }

    var title: String {
        switch self {
        case .core: "Core"
        case .lookAndFeel: "Look & Feel"
        case .notchPages: "Notch Pages"
        case .integrations: "Integrations"
        }
    }

    var sections: [SettingsSection] {
        switch self {
        case .core: [.general, .displays]
        case .lookAndFeel: [.appearance, .companion]
        case .notchPages: [.pages, .calendar]
        case .integrations: [.usage, .updates]
        }
    }
}

extension SettingsSection {
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .displays: "display"
        case .appearance: "paintbrush"
        case .companion: "pawprint"
        case .pages: "sparkles"
        case .calendar: "calendar"
        case .usage: "gauge.with.needle"
        case .updates: "arrow.down.circle"
        }
    }

    var badgeColor: Color {
        switch self {
        case .general: Color(nsColor: .systemGray)
        case .displays: Color(nsColor: .systemIndigo)
        case .appearance: Color(nsColor: .systemPurple)
        case .companion: Color(nsColor: .systemPink)
        case .pages: Color(nsColor: .systemOrange)
        case .calendar: Color(nsColor: .systemBlue)
        case .usage: Color(nsColor: .systemTeal)
        case .updates: Color(nsColor: .systemGreen)
        }
    }
}

/// What the sidebar has selected: a section, or while searching, a found setting.
private enum SidebarChoice: Hashable {
    case section(SettingsSection)
    case setting(String)
}

/// A found row to scroll to and highlight. Each choice is a new one, so choosing the same row again works.
private struct SettingJump: Equatable {
    let anchor: String
    let stamp = UUID()
}

private extension EnvironmentValues {
    @Entry var highlightedSetting: String? = nil
}

private struct SettingAnchor: ViewModifier {
    let id: String
    @Environment(\.highlightedSetting) private var highlighted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(highlighted == id ? 0.25 : 0))
                    .padding(.horizontal, -6).padding(.vertical, -4)
                    .animation(NotchMotion.micro(reduceMotion: reduceMotion), value: highlighted)
            }
            .id(id)
    }
}

private extension View {
    /// Lets search scroll here. `group` and `title` must be the same as in `SettingsView.searchItems`.
    func settingAnchor(_ group: String, _ title: String) -> some View { modifier(SettingAnchor(id: SettingsItem.anchor(group, title))) }
}

/// A search result in the sidebar: the setting and, under it, where it is.
struct SettingsResultRow: View {
    let item: SettingsItem

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                // The sidebar is narrow: both wrap rather than cut.
                Text(item.title).lineLimit(nil)
                if item.anchor != nil { Text(item.path).font(.caption).foregroundStyle(.secondary).lineLimit(nil) }
            }
        } icon: {
            SidebarIconBadge(symbol: item.section.icon, color: item.section.badgeColor)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Main Settings View

struct SettingsView: View {
    let store: CatNotchStore
    let focus: FocusModel
    let agenda: AgendaModel
    let usage: UsageModel
    let claude: ClaudeModel
    let update: UpdateModel
    let route: SettingsRoute

    @State private var section: SettingsSection? = .general
    @State private var searchText = ""
    @State private var foundID: String?
    @State private var jump: SettingJump?
    @State private var highlighted: String?

    // Store-synced state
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
    @State private var clipboardScreenshotsEnabled: Bool
    @State private var screenshotHistoryLimit: Int
    @State private var shelfAutoCleanupDays: Int
    @State private var showClaude: Bool
    @State private var pageOrder: [NotchPage]
    @State private var homeOrder: [HomeTile]
    @State private var closedClock: Bool
    @State private var closedCompanion: Bool
    @State private var externalBarLayout: ExternalBarLayout
    @State private var externalBarWidth: Double
    @State private var agentNotificationDisplay: AgentNotificationDisplay
    @State private var independentDisplayInteraction: Bool
    // UI state
    @State private var hideFullscreen: Bool
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var screens = NSScreen.screens
    @State private var pendingFlavor: Flavor?
    @State private var draggingPage: NotchPage?
    @State private var pageRestore: Task<Void, Never>?
    @State private var diagnosticsExpanded = false
    @State private var previewSound: NSSound?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: CatNotchStore, focus: FocusModel, agenda: AgendaModel, usage: UsageModel, claude: ClaudeModel, update: UpdateModel, route: SettingsRoute = SettingsRoute()) {
        self.route = route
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
        _clipboardScreenshotsEnabled = State(initialValue: store.data.clipboardScreenshotsEnabled)
        _screenshotHistoryLimit = State(initialValue: store.data.screenshotHistoryLimit)
        _shelfAutoCleanupDays = State(initialValue: store.data.shelfAutoCleanupDays)
        _showClaude = State(initialValue: store.data.showClaude)
        _pageOrder = State(initialValue: store.data.pageOrder)
        _homeOrder = State(initialValue: store.data.homeOrder)
        _closedClock = State(initialValue: store.data.closedClock)
        _closedCompanion = State(initialValue: store.data.closedCompanion)
        _externalBarLayout = State(initialValue: store.data.externalBarLayout)
        _externalBarWidth = State(initialValue: store.data.externalBarWidth)
        _agentNotificationDisplay = State(initialValue: store.data.agentNotificationDisplay)
        _independentDisplayInteraction = State(initialValue: store.data.independentDisplayInteraction)
        _hideFullscreen = State(initialValue: store.data.hideOnFullscreen)
    }

    private var activeSection: SettingsSection {
        section ?? .general
    }

    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var results: [SettingsItem] { isSearching ? SettingsSearch.results(searchText, in: searchItems) : [] }

    private var sidebarChoice: Binding<SidebarChoice?> {
        Binding(
            get: { isSearching ? foundID.map(SidebarChoice.setting) : section.map(SidebarChoice.section) },
            set: { choice in
                switch choice {
                case .section(let choice): section = choice
                case .setting(let id): if let item = results.first(where: { $0.id == id }) { open(item) }
                case nil: break
                }
            }
        )
    }

    private func open(_ item: SettingsItem) {
        foundID = item.id
        section = item.section
        if item.group == Self.diagnosticsGroup { diagnosticsExpanded = true }
        jump = item.anchor.map { SettingJump(anchor: $0) }
    }

    /// Its rows are folded away, so search has to open it to reach them.
    private static let diagnosticsGroup = "Advanced & Diagnostics"

    /// Everything search can find: each section, and each row in it that is there right now.
    var searchItems: [SettingsItem] {
        var items = SettingsSection.allCases.map { SettingsItem(section: $0, title: $0.title) }
        func add(_ section: SettingsSection, _ group: String, _ title: String, _ keywords: String = "", anchor: String? = nil) {
            items.append(SettingsItem(section: section, group: group, title: title, keywords: keywords, anchor: SettingsItem.anchor(group, anchor ?? title)))
        }
        add(.general, "Startup", "Open at login", "launch start automatically sign in")
        add(.general, "Keyboard Shortcuts", "Toggle Notch", "hotkey open close")
        add(.general, "Keyboard Shortcuts", "Open Settings", "hotkey preferences")
        add(.general, "App", "Quit CatNotch", "exit close stop")

        add(.displays, "Placement", "Show the Notch on", "monitor screen primary all displays external")
        add(.displays, "Placement", "Hide in fullscreen", "video games presentations")
        add(.displays, "Closed Notch", "Show the time", "clock")
        if hasNonNotchedDisplay {
            add(.displays, "Closed Notch", "External display layout", "monitor balanced glance compact pill")
            if externalBarLayout == .balancedGlance { add(.displays, "Closed Notch", "External display width", "monitor size") }
        }
        add(.displays, "Multi-Display", "Independent display interaction", "monitor screen hover")

        add(.appearance, "Theme", "Style", "black transparent glass look")
        add(.appearance, "Theme", "Flavour", "flavor colour color catppuccin " + Flavor.allCases.map(\.label).joined(separator: " "))
        add(.appearance, "Surface & Colour", "Background", "color fill")
        add(.appearance, "Surface & Colour", "Opacity", "color transparency")
        add(.appearance, "Surface & Colour", "Accent", "color rim highlight border")
        add(.appearance, "Effects", "Ambient glow", "light video music")

        add(.companion, "Visibility", "Show on Home", "cat tile")
        add(.companion, "Visibility", "Show in closed Notch", "cat")
        add(.companion, "Identity", "Character", "cat avatar")
        if character == .catppuccin { add(.companion, "Identity", "Coat", "cat colour color") }
        add(.companion, "Identity", "Custom photo", "picture image avatar")
        add(.companion, "Behavior", "Look around", "eyes pointer")
        add(.companion, "Behavior", "Sleep at night", "")
        add(.companion, "Behavior", "React to events", "")

        for page in pageOrder { add(.pages, "Notch Pages", page.label, "show hide page order reorder tab" + (page == .desk ? " timer" : "")) }
        add(.pages, "Now Playing & Home Layout", "Show Now Playing", "music track song")
        add(.pages, "Now Playing & Home Layout", "Home tile order", "reorder reset")
        add(.pages, "Focus Timer", "Session length", "minutes pomodoro")
        add(.pages, "Focus Timer", "Focus timer", "start pause reset pomodoro")
        add(.pages, "Files & Screenshots", "Monitor clipboard screenshots", "capture")
        add(.pages, "Files & Screenshots", "Screenshot history limit", "")
        add(.pages, "Files & Screenshots", "Shelf auto-cleanup", "delete remove old")

        add(.calendar, "Permissions", "Calendar access", "privacy allow icloud google events")
        add(.calendar, "Permissions", "Reminders access", "privacy allow icloud")
        if agenda.eventsAccess == .granted {
            for calendar in agenda.calendars { add(.calendar, "Visible Calendars", calendar.title, calendar.account, anchor: calendar.id) }
        }

        add(.usage, "AI Usage on Home", "Show AI usage on Home", "limits claude codex antigravity")
        if usage.masterOn { add(.usage, "AI Usage on Home", "Usage style", "rings orbs") }
        add(.usage, "Notifications", "Completion notifications", "agent finished done alerts")
        for (name, app, prompts) in Self.agentApps {
            add(.usage, name, "Show usage on Home", "limits")
            add(.usage, name, prompts, "hooks approvals questions permissions agent")
            if claude.isOn(app) {
                add(.usage, name, "Completion sound", "preview notification")
                if app == .codex && !claude.codexNeedsTrust { add(.usage, name, "Codex hooks", "trust review") }
            }
        }
        add(.usage, "Agent Prompt Routing", "Show agent prompts on", "display monitor")

        add(.updates, "Software Update", "Check for updates", "version release notes what's new install")
        add(.updates, "Software Update", "Check automatically", "frequency daily weekly")
        add(.updates, "Links", "CatNotch on GitHub", "source code issues")
        add(.updates, Self.diagnosticsGroup, "Hook server", "port troubleshooting")
        add(.updates, Self.diagnosticsGroup, "Data & Logs", "finder folder troubleshooting")
        return items
    }

    /// The agents with their own group in the AI section, and what each one's prompts switch is called.
    private static let agentApps: [(name: String, app: AIApp, prompts: String)] = [
        ("Claude Code", .claude, "Show Claude Code prompts on the Notch"),
        ("Antigravity", .antigravity, "Show Antigravity approvals on the Notch"),
        ("Codex", .codex, "Show Codex sessions, approvals and questions on the Notch"),
    ]

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                let results = results
                List(selection: sidebarChoice) {
                    if isSearching {
                        ForEach(results) { item in
                            SettingsResultRow(item: item)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                // The list says nothing when its selected row is clicked again, and that should jump again too.
                                .simultaneousGesture(TapGesture().onEnded { open(item) })
                                .tag(SidebarChoice.setting(item.id))
                        }
                    } else {
                        ForEach(SettingsGroup.allCases) { group in
                            Section(group.title) {
                                ForEach(group.sections) { item in
                                    Label {
                                        Text(item.title)
                                    } icon: {
                                        SidebarIconBadge(symbol: item.icon, color: item.badgeColor)
                                    }
                                    .tag(SidebarChoice.section(item))
                                }
                            }
                        }
                    }
                }
                .overlay { if isSearching && results.isEmpty { ContentUnavailableView.search(text: searchText) } }
                .listStyle(.sidebar)
                .searchable(text: $searchText, placement: .sidebar, prompt: "Search settings")
                .onSubmit(of: .search) { if let first = self.results.first { open(first) } }

                Divider()
                GitHubLinkButton {
                    NSWorkspace.shared.open(catNotchGitHubURL)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 250)
        } detail: {
            ScrollViewReader { proxy in
                Form {
                    switch activeSection {
                    case .general: generalSection
                    case .displays: displaysSection
                    case .appearance: appearanceSection
                    case .companion: companionSection
                    case .pages: pagesAndFeaturesSection
                    case .calendar: calendarAndRemindersSection
                    case .usage: aiAndAgentsSection
                    case .updates: updatesAndAboutSection
                    }
                }
                .formStyle(.grouped)
                .environment(\.highlightedSetting, highlighted)
                .task(id: jump) {
                    highlighted = nil
                    guard let jump else { return }
                    do {
                        try await Task.sleep(for: .milliseconds(120)) // the section it is in has to be built first
                        withAnimation(NotchMotion.page(reduceMotion: reduceMotion)) { proxy.scrollTo(jump.anchor, anchor: .center) }
                        highlighted = jump.anchor
                        try await Task.sleep(for: .seconds(1.8))
                        highlighted = nil
                    } catch {} // another row was chosen: its own task takes over
                }
            }
            .navigationTitle(activeSection.title)
        }
        .frame(width: settingsWindowSize.width, height: settingsWindowSize.height)
        .onChange(of: searchText) { foundID = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            opensAtLogin = SMAppService.mainApp.status == .enabled
        }
        .onChange(of: route.page, initial: true) { _, page in
            guard let page else { return }
            searchText = ""
            section = page
            route.page = nil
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
        clipboardScreenshotsEnabled = data.clipboardScreenshotsEnabled
        screenshotHistoryLimit = data.screenshotHistoryLimit
        shelfAutoCleanupDays = data.shelfAutoCleanupDays
        showClaude = data.showClaude
        pageOrder = data.pageOrder
        homeOrder = data.homeOrder
        closedClock = data.closedClock
        closedCompanion = data.closedCompanion
        externalBarLayout = data.externalBarLayout
        externalBarWidth = data.externalBarWidth
        agentNotificationDisplay = data.agentNotificationDisplay
        independentDisplayInteraction = data.independentDisplayInteraction
        hideFullscreen = data.hideOnFullscreen
    }

    // MARK: - 1. General

    @ViewBuilder private var generalSection: some View {
        if let loginError {
            Section {
                InlineStatusBanner(
                    tone: .error,
                    symbol: "exclamationmark.triangle.fill",
                    message: loginError,
                    actionTitle: "Open Login Items"
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }

        Section("Startup") {
            SettingsToggleRow(
                title: "Open at login",
                subtitle: "Launch CatNotch automatically when you sign in.",
                isOn: Binding(get: { opensAtLogin }, set: { setLogin($0) })
            )
            .settingAnchor("Startup", "Open at login")
        }

        Section {
            LabeledContent {
                Text("⌘ ⌥ .")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            } label: {
                Text("Toggle Notch")
                Text("Open or close the Notch from any app.")
            }
            .settingAnchor("Keyboard Shortcuts", "Toggle Notch")
            LabeledContent {
                Text("⌘ ⌥ ,")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            } label: {
                Text("Open Settings")
                Text("Jump straight to CatNotch Settings.")
            }
            .settingAnchor("Keyboard Shortcuts", "Open Settings")
        } header: {
            Text("Keyboard Shortcuts")
        } footer: {
            Text("Global shortcuts are active whenever CatNotch is running.")
        }

        Section("App") {
            LabeledContent {
                Button("Quit CatNotch", role: .destructive) { NSApp.terminate(nil) }
            } label: {
                Text("Quit CatNotch")
                Text("Closes the Notch bar and stops local AI hook listeners.")
            }
            .settingAnchor("App", "Quit CatNotch")
        }
    }

    // MARK: - 2. Displays & Notch

    private var hasNonNotchedDisplay: Bool { screens.contains { $0.safeAreaInsets.top == 0 } }

    /// An unplugged chosen display shows as the primary, which is what the Notch does with it.
    private var shownDisplay: DisplaySelection {
        if case .chosen(let id) = selection, !screens.contains(where: { $0.displayID == id }) { return .primary }
        return selection
    }

    @ViewBuilder private var displaysSection: some View {
        Section("Placement") {
            Picker(selection: Binding(get: { shownDisplay }, set: { choice in selection = choice; store.update { $0.displaySelection = choice } })) {
                Text("Primary display").tag(DisplaySelection.primary)
                Text("All displays").tag(DisplaySelection.all)
                ForEach(screens, id: \.self) { screen in
                    if let id = screen.displayID { Text(screen.localizedName).tag(DisplaySelection.chosen(id)) }
                }
            } label: {
                Text("Show the Notch on")
                Text("Notched MacBooks hug the camera cutout; external monitors use the layout below.")
            }
            .settingAnchor("Placement", "Show the Notch on")

            SettingsToggleRow(
                title: "Hide in fullscreen",
                subtitle: "Automatically hides during fullscreen video, games, and presentations.",
                isOn: Binding(get: { hideFullscreen }, set: { on in hideFullscreen = on; store.update { $0.hideOnFullscreen = on } })
            )
            .settingAnchor("Placement", "Hide in fullscreen")
        }

        Section("Closed Notch") {
            SettingsToggleRow(
                title: "Show the time",
                subtitle: "On notched MacBooks and Compact Pill, music, headphones or focus can take its place.",
                isOn: Binding(get: { closedClock }, set: { on in closedClock = on; store.update { $0.closedClock = on } })
            )
            .settingAnchor("Closed Notch", "Show the time")

            if hasNonNotchedDisplay {
                Picker(selection: Binding(
                    get: { externalBarLayout },
                    set: { layout in externalBarLayout = layout; store.update { $0.externalBarLayout = layout } }
                )) {
                    Text("Balanced Glance").tag(ExternalBarLayout.balancedGlance)
                    Text("Compact Pill").tag(ExternalBarLayout.compactPill)
                } label: {
                    Text("External display layout")
                    Text("Controls the closed bar geometry on non-notched monitors.")
                }
                .settingAnchor("Closed Notch", "External display layout")

                if externalBarLayout == .balancedGlance {
                    MetricSliderRow(
                        title: "External display width",
                        subtitle: "Default \(Int(NotchSize.defaultExternalWidth)) pt matches the Mac notch ratio.",
                        value: Binding(
                            get: { externalBarWidth },
                            set: { width in externalBarWidth = width; store.update { $0.externalBarWidth = width } }
                        ),
                        range: Double(NotchSize.externalWidthRange.lowerBound)...Double(NotchSize.externalWidthRange.upperBound),
                        step: 10,
                        defaultValue: Double(NotchSize.defaultExternalWidth),
                        valueText: { "\(Int($0.rounded())) pt" },
                        onReset: {
                            let resetWidth = Double(NotchSize.defaultExternalWidth)
                            externalBarWidth = resetWidth
                            store.update { $0.externalBarWidth = resetWidth }
                        }
                    )
                    .settingAnchor("Closed Notch", "External display width")
                }
            }
        }

        Section("Multi-Display") {
            SettingsToggleRow(
                title: "Independent display interaction",
                subtitle: "Hovering, expanding, and typing on one Notch stays independent of other displays.",
                isOn: Binding(
                    get: { independentDisplayInteraction },
                    set: { on in independentDisplayInteraction = on; store.update { $0.independentDisplayInteraction = on } }
                )
            )
            .settingAnchor("Multi-Display", "Independent display interaction")
        }
    }

    // MARK: - 3. Appearance

    private var flavorBinding: Binding<Flavor> {
        Binding(
            get: { flavor },
            set: { choice in
                guard choice != flavor else { return }
                if tint.fill != nil || tint.rim != nil {
                    pendingFlavor = choice
                } else {
                    applyFlavor(choice, resetCustomColors: false)
                }
            }
        )
    }

    private func applyFlavor(_ choice: Flavor, resetCustomColors: Bool) {
        flavor = choice
        if resetCustomColors {
            tint.fill = nil
            tint.rim = nil
            store.update { $0.notchFlavor = choice; $0.notchColor = nil; $0.notchAccent = nil }
        } else {
            store.update { $0.notchFlavor = choice }
        }
    }

    @ViewBuilder private var appearanceSection: some View {
        let isBlack = style == .black

        Section("Theme") {
            Picker("Style", selection: Binding(get: { style }, set: { choice in style = choice; store.update { $0.notchStyle = choice } })) {
                ForEach(NotchStyle.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .settingAnchor("Theme", "Style")

            Picker(selection: flavorBinding) {
                ForEach(Flavor.allCases, id: \.self) { Text($0.label).tag($0) }
            } label: {
                Text("Flavour")
                Text("Switching flavour prompts before replacing custom colours.")
            }
            .pickerStyle(.segmented)
            .confirmationDialog(
                "Reset custom colours for \(pendingFlavor?.label ?? "new flavour")?",
                isPresented: Binding(get: { pendingFlavor != nil }, set: { if !$0 { pendingFlavor = nil } }),
                titleVisibility: .visible
            ) {
                Button("Reset & Switch", role: .destructive) {
                    if let choice = pendingFlavor {
                        applyFlavor(choice, resetCustomColors: true)
                    }
                    pendingFlavor = nil
                }
                Button("Cancel", role: .cancel) {
                    pendingFlavor = nil
                }
            } message: {
                Text("Switching flavour will clear your custom Background and Accent hex colours.")
            }
            .settingAnchor("Theme", "Flavour")
        }

        Section("Surface & Colour") {
            ColorPicker(
                selection: colorBinding(get: { tint.fill ?? flavor.base }) { hex in tint.fill = hex; store.update { $0.notchColor = hex } },
                supportsOpacity: false
            ) {
                Text("Background")
                Text(isBlack ? "Unavailable in Black style" : "Custom fill for Transparent and Glass.")
            }
            .disabled(isBlack)
            .settingAnchor("Surface & Colour", "Background")

            MetricSliderRow(
                title: "Opacity",
                subtitle: isBlack ? "Unavailable in Black style" : nil,
                value: Binding(get: { tint.opacity }, set: { value in tint.opacity = value; store.update { $0.notchOpacity = value } }),
                range: 0.2...1.0,
                step: 0.05,
                defaultValue: NotchTint.defaultOpacity,
                valueText: { "\(Int(($0 * 100).rounded()))%" },
                onReset: {
                    tint.opacity = NotchTint.defaultOpacity
                    store.update { $0.notchOpacity = NotchTint.defaultOpacity }
                }
            )
            .disabled(isBlack)
            .settingAnchor("Surface & Colour", "Opacity")

            LabeledContent {
                HStack(spacing: 6) {
                    NoSwatchButton(chosen: tint.rim == nil) {
                        tint.rim = nil
                        store.update { $0.notchAccent = nil }
                    }
                    ForEach(flavor.accents, id: \.name) { accent in
                        SwatchButton(name: accent.name, hex: accent.hex, chosen: tint.rim == accent.hex) {
                            tint.rim = accent.hex
                            store.update { $0.notchAccent = accent.hex }
                        }
                    }
                    ColorPicker(
                        "Custom accent",
                        selection: colorBinding(get: { tint.rim ?? flavor.mauve }) { hex in tint.rim = hex; store.update { $0.notchAccent = hex } },
                        supportsOpacity: false
                    )
                    .labelsHidden()
                }
            } label: {
                Text("Accent")
                Text("Thin highlight along the Notch sides and bottom.")
            }
            .settingAnchor("Surface & Colour", "Accent")
        }

        Section("Effects") {
            SettingsToggleRow(
                title: "Ambient glow",
                subtitle: "A soft video light on Home while music plays, in the companion's colour.",
                isOn: Binding(get: { ambient }, set: { on in ambient = on; store.update { $0.ambientVideo = on } })
            )
            .settingAnchor("Effects", "Ambient glow")
        }
    }

    // MARK: - 4. Companion

    @ViewBuilder private var companionSection: some View {
        Section("Visibility") {
            SettingsToggleRow(
                title: "Show on Home",
                subtitle: "Displays your companion tile on the Home page.",
                isOn: Binding(get: { showAvatar }, set: { on in showAvatar = on; store.update { $0.showAvatar = on } })
            )
            .settingAnchor("Visibility", "Show on Home")
            SettingsToggleRow(
                title: "Show in closed Notch",
                subtitle: "Places your companion on the left of the closed Notch. Yields to music, headphones or focus on MacBooks.",
                isOn: Binding(get: { closedCompanion }, set: { on in closedCompanion = on; store.update { $0.closedCompanion = on } })
            )
            .settingAnchor("Visibility", "Show in closed Notch")
        }

        Section("Identity") {
            LabeledContent("Character") {
                HStack(spacing: 2) {
                    ForEach(CompanionCharacter.allCases.filter { $0 != .photo }, id: \.self) { item in
                        characterButton(item) {
                            CompanionStill(character: item, flavor: flavor, coat: coat.map(flavor.accent(named:)), size: 22)
                        }
                    }
                    characterButton(.photo) {
                        if let image = CompanionTile.thumbnail(photo) {
                            Image(nsImage: image).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(Circle())
                        } else {
                            Image(systemName: "photo.badge.plus").font(.system(size: 14))
                        }
                    }
                }
            }
            .settingAnchor("Identity", "Character")

            if character == .catppuccin {
                LabeledContent("Coat") {
                    HStack(spacing: 6) {
                        ForEach(flavor.accents, id: \.name) { accent in
                            SwatchButton(name: accent.name, hex: accent.hex, chosen: (coat ?? "Mauve") == accent.name) {
                                coat = accent.name
                                store.update { $0.catAccent = accent.name }
                            }
                        }
                    }
                }
                .settingAnchor("Identity", "Coat")
            }

            LabeledContent {
                HStack(spacing: 8) {
                    Button(photo == nil ? "Choose…" : "Change…") {
                        if choosePhoto() {
                            withAnimation(NotchMotion.micro(reduceMotion: reduceMotion)) {
                                character = .photo
                            }
                            store.update { $0.avatar = .photo }
                        }
                    }
                    if photo != nil {
                        Button("Remove", role: .destructive) { removePhoto() }
                    }
                }
            } label: {
                Text("Custom photo")
                Text(photo == nil ? "Use a PNG, JPEG, GIF, or WebP." : "Using your selected image.")
            }
            .settingAnchor("Identity", "Custom photo")
        }

        Section("Behavior") {
            SettingsToggleRow(
                title: "Look around",
                subtitle: "It turns its head and eyes on its own and follows the pointer.",
                isOn: Binding(get: { look }, set: { on in look = on; store.update { $0.companionLook = on } })
            )
            .settingAnchor("Behavior", "Look around")
            SettingsToggleRow(
                title: "Sleep at night",
                subtitle: "It sleeps from 23:00 to 06:00.",
                isOn: Binding(get: { sleeps }, set: { on in sleeps = on; store.update { $0.companionSleepOn = on } })
            )
            .settingAnchor("Behavior", "Sleep at night")
            SettingsToggleRow(
                title: "React to events",
                subtitle: "It perks up on a new track, a finished task or a timer.",
                isOn: Binding(get: { reacts }, set: { on in reacts = on; store.update { $0.companionReact = on } })
            )
            .settingAnchor("Behavior", "React to events")
        }
    }

    // MARK: - 5. Pages & Features

    @ViewBuilder private var pagesAndFeaturesSection: some View {
        Section {
            ForEach(pageOrder, id: \.self) { page in
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .help("Drag to reorder")
                    Image(systemName: page.symbol)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Toggle(page.label, isOn: pageBinding(for: page))
                }
                .padding(.vertical, 1)
                .contentShape(Rectangle())
                .onDrag {
                    draggingPage = page
                    return NSItemProvider(object: page.rawValue as NSString)
                }
                .onDrop(of: [.plainText], delegate: NotchPageDropDelegate(
                    target: page,
                    draggingPage: $draggingPage,
                    pageOrder: $pageOrder,
                    restore: $pageRestore,
                    saved: { store.data.pageOrder },
                    onCommit: { updated in
                        store.update { $0.pageOrder = updated }
                    }
                ))
                .settingAnchor("Notch Pages", page.label)
            }
        } header: {
            HStack {
                Text("Notch Pages")
                Spacer()
                Button("Reset Order") {
                    let reset = NotchPage.reorderableDefaultOrder
                    withAnimation(NotchMotion.list(reduceMotion: reduceMotion)) {
                        pageOrder = reset
                    }
                    store.update { $0.pageOrder = reset }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(pageOrder == NotchPage.reorderableDefaultOrder)
            }
        } footer: {
            Text("Drag rows here, or hold ⌘ and drag page tabs directly in the Notch — changes sync both ways.")
        }

        Section("Now Playing & Home Layout") {
            SettingsToggleRow(
                title: "Show Now Playing",
                subtitle: "Shows the active track on Home and in the closed Notch.",
                isOn: Binding(get: { showMusic }, set: { on in showMusic = on; store.update { $0.showMusic = on } })
            )
            .settingAnchor("Now Playing & Home Layout", "Show Now Playing")

            LabeledContent {
                Button("Reset Order") {
                    let reset = HomeTile.defaultOrder
                    homeOrder = reset
                    store.update { $0.homeOrder = reset }
                }
                .disabled(homeOrder == HomeTile.defaultOrder)
            } label: {
                Text("Home tile order")
                Text("Hold ⌘ and drag tiles on Home to reorder them.")
            }
            .settingAnchor("Now Playing & Home Layout", "Home tile order")
        }

        Section("Focus Timer") {
            Picker("Session length", selection: Binding(get: { focus.minutes }, set: { focus.setMinutes($0) })) {
                ForEach(FocusLength.options(including: focus.minutes), id: \.self) { Text(FocusLength.format($0)).tag($0) }
            }
            .settingAnchor("Focus Timer", "Session length")
            LabeledContent(focus.phase.title) {
                HStack {
                    if focus.phase != .idle && focus.phase != .finished {
                        Text(FocusLength.clock(seconds: focus.remaining)).monospacedDigit()
                    }
                    Button(focus.phase.action, action: focus.toggle)
                    Button("Reset", action: focus.reset).disabled(focus.phase == .idle)
                }
            }
            .settingAnchor("Focus Timer", "Focus timer")
        }

        Section("Files & Screenshots") {
            Toggle("Monitor clipboard screenshots", isOn: Binding(
                get: { clipboardScreenshotsEnabled },
                set: { on in clipboardScreenshotsEnabled = on; store.update { $0.clipboardScreenshotsEnabled = on } }
            ))
            .settingAnchor("Files & Screenshots", "Monitor clipboard screenshots")
            Picker("Screenshot history limit", selection: Binding(
                get: { screenshotHistoryLimit },
                set: { limit in screenshotHistoryLimit = limit; store.update { $0.screenshotHistoryLimit = limit } }
            )) {
                Text("Unlimited").tag(0)
                Text("20 items").tag(20)
                Text("50 items").tag(50)
                Text("100 items").tag(100)
            }
            .settingAnchor("Files & Screenshots", "Screenshot history limit")
            Picker("Shelf auto-cleanup", selection: Binding(
                get: { shelfAutoCleanupDays },
                set: { days in shelfAutoCleanupDays = days; store.update { $0.shelfAutoCleanupDays = days } }
            )) {
                Text("Off").tag(0)
                Text("After 1 day").tag(1)
                Text("After 7 days").tag(7)
                Text("After 30 days").tag(30)
            }
            .settingAnchor("Files & Screenshots", "Shelf auto-cleanup")
            Text("Auto-cleanup only removes unpinned shelf items. Original files are never deleted.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func pageBinding(for page: NotchPage) -> Binding<Bool> {
        switch page {
        case .desk:
            return Binding(get: { showDesk }, set: { on in showDesk = on; store.update { $0.showDesk = on } })
        case .calendar:
            return Binding(get: { agenda.showCalendar }, set: { on in store.update { $0.showCalendar = on } })
        case .reminders:
            return Binding(get: { showReminders }, set: { on in showReminders = on; store.update { $0.showReminders = on } })
        case .files:
            return Binding(get: { showFiles }, set: { on in showFiles = on; store.update { $0.showFiles = on } })
        case .claude:
            return Binding(get: { showClaude }, set: { on in showClaude = on; store.update { $0.showClaude = on } })
        case .home:
            return .constant(true)
        }
    }

    // MARK: - 6. Calendar & Reminders

    @ViewBuilder private var calendarAndRemindersSection: some View {
        Section("Permissions") {
            PermissionStatusRow(
                title: "Calendar access",
                subtitle: "Required to show upcoming events.",
                access: agenda.eventsAccess,
                onAllow: { agenda.allowCalendar() },
                onOpenSettings: { openPrivacySettings("Privacy_Calendars") }
            )
            .settingAnchor("Permissions", "Calendar access")

            PermissionStatusRow(
                title: "Reminders access",
                subtitle: "Required to show and complete reminders.",
                access: agenda.remindersAccess,
                onAllow: { agenda.allowReminders() },
                onOpenSettings: { openPrivacySettings("Privacy_Reminders") }
            )
            .settingAnchor("Permissions", "Reminders access")
        }

        if agenda.eventsAccess == .granted {
            Section("Visible Calendars") {
                if let note = Agenda.calendarListNote(pageOn: agenda.showCalendar, isEmpty: agenda.calendars.isEmpty) {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(agenda.calendars) { calendar in
                        Toggle(isOn: Binding(get: { !agenda.hidden.contains(calendar.id) }, set: { store.setCalendar(calendar.id, shown: $0) })) {
                            Label {
                                Text(calendar.title)
                                if !calendar.account.isEmpty {
                                    Text(calendar.account).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "circle.fill").foregroundStyle(Color(hex: calendar.color))
                            }
                        }
                        .settingAnchor("Visible Calendars", calendar.id)
                    }
                }
            }
        }
    }

    private func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 7. AI & Agents

    @ViewBuilder private var aiAndAgentsSection: some View {
        Section("AI Usage on Home") {
            SettingsToggleRow(
                title: "Show AI usage on Home",
                subtitle: "Master switch for Home usage cards and local credential consent.",
                isOn: Binding(get: { usage.masterOn }, set: { usage.setAvailable($0) })
            )
            .settingAnchor("AI Usage on Home", "Show AI usage on Home")
            if usage.masterOn {
                Picker("Usage style", selection: Binding(get: { usage.rings }, set: { usage.rings = $0 })) {
                    Text("Rings").tag(true)
                    Text("Orbs").tag(false)
                }
                .pickerStyle(.segmented)
                .settingAnchor("AI Usage on Home", "Usage style")
            }
        }

        Section("Notifications") {
            Picker(selection: Binding(
                get: { store.data.claudeHooks.completionMode },
                set: { mode in store.update { $0.claudeHooks.completionMode = mode } }
            )) {
                ForEach(AgentCompletionNotificationMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            } label: {
                Text("Completion notifications")
                Text("Smart groups sub-agent completions quietly and highlights main session completions.")
            }
            .settingAnchor("Notifications", "Completion notifications")
        }

        appSection(
            "Claude Code",
            provider: .claude,
            app: .claude,
            prompts: "Show Claude Code prompts on the Notch",
            soundLabel: "Completion sound",
            note: "Using \(claude.settingsFileDisplay). Set CLAUDE_CONFIG_DIR before launching to use a different folder."
        )
        appSection(
            "Antigravity",
            provider: .antigravity,
            app: .antigravity,
            prompts: "Show Antigravity approvals on the Notch",
            soundLabel: "Completion sound",
            note: "Reopen Antigravity after switching this on, so it loads the hook."
        )
        appSection(
            "Codex",
            provider: .codex,
            app: .codex,
            prompts: "Show Codex sessions, approvals and questions on the Notch",
            soundLabel: "Completion sound",
            note: "New hooks need review in Codex. Open Settings › Hooks and trust CatNotch’s hooks. In the Codex CLI, use /hooks."
        )

        if let problem = claude.problem {
            Section {
                InlineStatusBanner(tone: .error, symbol: "exclamationmark.triangle.fill", message: problem)
            }
        }

        Section("Agent Prompt Routing") {
            Picker("Show agent prompts on", selection: Binding(
                get: { agentNotificationDisplay },
                set: { mode in agentNotificationDisplay = mode; store.update { $0.agentNotificationDisplay = mode } }
            )) {
                Text("Active display").tag(AgentNotificationDisplay.activeDisplay)
                Text("Primary display").tag(AgentNotificationDisplay.primaryDisplay)
                Text("All displays").tag(AgentNotificationDisplay.allDisplays)
            }
            .settingAnchor("Agent Prompt Routing", "Show agent prompts on")
        }

        Section {
            SourceNote(source: .aiUsage)
            SourceNote(source: .claude)
        }
    }

    @ViewBuilder private func appSection(
        _ title: String,
        provider: LimitsProvider,
        app: AIApp,
        prompts: String,
        soundLabel: String,
        note: String? = nil
    ) -> some View {
        Section(title) {
            Toggle("Show usage on Home", isOn: Binding(
                get: { usage.masterOn && usage.shows(provider) },
                set: { on in usage.setShows(provider, on) }
            ))
            .disabled(!usage.masterOn)
            .settingAnchor(title, "Show usage on Home")

            SettingsToggleRow(
                title: prompts,
                subtitle: note,
                isOn: Binding(get: { claude.isOn(app) }, set: { claude.setPrompts(app, $0) })
            )
            .settingAnchor(title, prompts)

            if claude.isOn(app) {
                SoundPickerRow(
                    title: soundLabel,
                    selection: Binding(get: { claude.sound(app) ?? "" }, set: { claude.setSound(app, $0.isEmpty ? nil : $0) }),
                    onPreview: { playPreviewSound($0) }
                )
                .settingAnchor(title, soundLabel)

                if app == .codex {
                    if claude.codexNeedsTrust {
                        InlineStatusBanner(
                            tone: .warning,
                            symbol: "exclamationmark.shield.fill",
                            message: "CatNotch added new Codex hooks. Trust them in Codex, or Codex keeps skipping them.",
                            actionTitle: "Open Codex"
                        ) {
                            claude.openCodexForHookReview()
                        }
                    } else {
                        LabeledContent("Codex hooks") {
                            Button("Open Codex to review hooks") { claude.openCodexForHookReview() }
                        }
                        .settingAnchor(title, "Codex hooks")
                    }
                }
            }
        }
    }

    private func playPreviewSound(_ name: String) {
        guard !name.isEmpty, let url = ClaudeSounds.url(name) else { return }
        previewSound?.stop()
        previewSound = NSSound(contentsOf: url, byReference: true)
        previewSound?.play()
    }

    // MARK: - 8. Updates & About

    @ViewBuilder private var updatesAndAboutSection: some View {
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
            .settingAnchor("Software Update", "Check for updates")

            Picker("Check automatically", selection: Binding(get: { updateFrequency }, set: { choice in updateFrequency = choice; store.update { $0.updateFrequency = choice } })) {
                ForEach(UpdateFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .settingAnchor("Software Update", "Check automatically")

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
            Text("Software Update")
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

        Section("Links") {
            LabeledContent {
                Button("Open GitHub") {
                    NSWorkspace.shared.open(catNotchGitHubURL)
                }
            } label: {
                Text("CatNotch on GitHub")
                Text("Source code, releases, and issue tracker.")
            }
            .settingAnchor("Links", "CatNotch on GitHub")
        }

        Section(Self.diagnosticsGroup) {
            DisclosureGroup(isExpanded: $diagnosticsExpanded) {
                LabeledContent("Hook server") {
                    HStack(spacing: 8) {
                        StatusPill(
                            text: claude.hookPort > 0 ? "Active" : "Inactive",
                            tone: claude.hookPort > 0 ? .success : .neutral
                        )
                        if claude.hookPort > 0 {
                            Text("127.0.0.1:\(claude.hookPort)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .settingAnchor(Self.diagnosticsGroup, "Hook server")
                LabeledContent {
                    Button("Reveal in Finder") {
                        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        let dir = support.appendingPathComponent("CatNotch")
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.activateFileViewerSelecting([dir])
                    }
                } label: {
                    Text("Data & Logs")
                    Text("~/Library/Application Support/CatNotch")
                }
                .settingAnchor(Self.diagnosticsGroup, "Data & Logs")
            } label: {
                Text("Hook server & troubleshooting")
            }
        }
    }

    private func levelBadge(_ level: UpdateLevel) -> some View {
        let tone: StatusPill.Tone = switch level {
        case .critical: .error
        case .bugFix: .warning
        case .info: .info
        }
        return StatusPill(text: level.label, tone: tone)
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

    // MARK: - Helpers

    private func colorBinding(get: @escaping () -> UInt32, set: @escaping (UInt32) -> Void) -> Binding<Color> {
        Binding(get: { Color(hex: get()) }, set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            func byte(_ v: CGFloat) -> UInt32 { UInt32((v * 255).rounded()) }
            set(byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent))
        })
    }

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

    private func choosePhoto() -> Bool {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .gif, .webP]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        store.setPhoto(url)
        photo = store.data.photo
        return true
    }

    private func removePhoto() {
        store.update { $0.photo = nil; if $0.avatar == .photo { $0.avatar = .ghost } }
        photo = nil
        if character == .photo { character = .ghost }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            let code = (error as NSError).code
            loginLogger.error("Could not turn open at login \(on ? "on" : "off", privacy: .public) (code: \(code, privacy: .public))")
            loginError = "Could not update Login Item (error \(code))."
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Reusable Components

private struct SidebarIconBadge: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(color, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
            }
        }
    }
}

private struct MetricSliderRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let defaultValue: Double
    let valueText: (Double) -> String
    let onReset: () -> Void

    private var isDefault: Bool {
        abs(value - defaultValue) < 0.0001
    }

    private var defaultFraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0.5 }
        return CGFloat((defaultValue - range.lowerBound) / span)
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.45))
                            .frame(width: 1, height: 6)
                            .offset(x: max(6, min(geo.size.width - 7, (geo.size.width - 14) * defaultFraction + 7)), y: 6)
                        Slider(value: $value, in: range, step: step)
                    }
                }
                .frame(width: 140, height: 22)
                .accessibilityLabel(title)

                Text(valueText(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)

                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Reset to default")
                .accessibilityLabel("Reset \(title) to default")
                .opacity(isDefault ? 0 : 1)
                .disabled(isDefault)
            }
        } label: {
            Text(title)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
            }
        }
    }
}

private struct SoundPickerRow: View {
    let title: String
    @Binding var selection: String
    let onPreview: (String) -> Void

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Picker(title, selection: $selection) {
                    Text("None").tag("")
                    ForEach(ClaudeSounds.all, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .fixedSize()

                Button {
                    onPreview(selection)
                } label: {
                    Image(systemName: "speaker.wave.2")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(selection.isEmpty)
                .help("Preview sound")
                .accessibilityLabel("Preview \(title)")
            }
        }
    }
}

private struct StatusPill: View {
    enum Tone {
        case success, info, warning, error, neutral

        var color: Color {
            switch self {
            case .success: .green
            case .info: .blue
            case .warning: .orange
            case .error: .red
            case .neutral: .secondary
            }
        }
    }

    let text: String
    let tone: Tone

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tone.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(tone.color.opacity(0.14), in: Capsule())
    }
}

private struct PermissionStatusRow: View {
    let title: String
    let subtitle: String
    let access: AgendaAccess
    let onAllow: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                switch access {
                case .granted:
                    StatusPill(text: "Allowed", tone: .success)
                case .unknown:
                    StatusPill(text: "Not Requested", tone: .warning)
                    Button("Allow", action: onAllow)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                case .denied:
                    StatusPill(text: "Denied", tone: .error)
                    Button("Open System Settings", action: onOpenSettings)
                        .controlSize(.small)
                }
            }
        } label: {
            Text(title)
            Text(subtitle)
        }
    }
}

private struct InlineStatusBanner: View {
    enum Tone {
        case info, warning, error

        var color: Color {
            switch self {
            case .info: .blue
            case .warning: .orange
            case .error: .red
            }
        }
    }

    let tone: Tone
    let symbol: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tone.color)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tone.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tone.color.opacity(0.25), lineWidth: 1)
        )
    }
}

struct NotchPageDropDelegate: DropDelegate {
    let target: NotchPage
    @Binding var draggingPage: NotchPage?
    @Binding var pageOrder: [NotchPage]
    @Binding var restore: Task<Void, Never>?
    let saved: () -> [NotchPage]
    let onCommit: ([NotchPage]) -> Void

    func dropExited(info: DropInfo) { exited() }

    /// The drag left this row. SwiftUI never says a drag ended, so unless another row takes it, wait for the button to
    /// come up (a release outside every row is no drop) and put the saved order back.
    func exited() {
        restore?.cancel()
        restore = Task { @MainActor in
            while NSEvent.pressedMouseButtons & 1 != 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled, draggingPage != nil else { return }
            pageOrder = saved()
            draggingPage = nil
        }
    }

    func dropEntered(info: DropInfo) {
        restore?.cancel()
        guard let draggingPage, draggingPage != target else { return }
        let updated = NotchPageOrder.reorder(pageOrder, moving: draggingPage, to: target)
        if updated != pageOrder {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                pageOrder = updated
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        onCommit(pageOrder)
        draggingPage = nil
        return true
    }
}

/// The one line of how a reading is got, with the whole list under a disclosure.
private struct SourceNote: View {
    let source: DataSource
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(source.summary).font(.caption).foregroundStyle(.secondary)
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
                    ForEach(source.lines, id: \.self) {
                        Text($0).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .transition(.opacity)
            }
        }
    }
}

private struct BulletLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.font(.system(size: 4)).foregroundStyle(.secondary)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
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
            .padding(.horizontal, 18).padding(.vertical, 12)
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
