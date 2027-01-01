import AppKit
import Carbon.HIToolbox
import CatNotchCore

// No Dock icon comes from LSUIElement in the Info.plist.
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController?
    private static let isHostedTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private static let isUITesting = CommandLine.arguments.contains("--uitesting") || ProcessInfo.processInfo.environment["CATNOTCH_UI_TESTING"] == "1"

    /// Creating it imports the old DeskNotch store on first launch.
    private let store: CatNotchStore = {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["CATNOTCH_STORE_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            return CatNotchStore(directory: url, legacyDirectory: url.appendingPathComponent("legacy-unused"))
        }
        if isHostedTest || isUITesting {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("catnotch-test-store-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            return CatNotchStore(directory: url, legacyDirectory: url.appendingPathComponent("legacy-unused"))
        }
        return CatNotchStore.standard()
    }()
    private lazy var focus = FocusModel(store: store)
    private lazy var tasks = TaskModel(store: store)
    private lazy var nowPlaying = NowPlayingModel(store: store)
    private lazy var agenda = AgendaModel(store: store)
    private lazy var shelf = ShelfModel(store: store)
    private lazy var screenshots = ScreenshotModel(store: store)
    private lazy var system = SystemModel()
    private lazy var usage = UsageModel(store: store)
    private lazy var update = UpdateModel(store: store)
    private lazy var claude = ClaudeModel(store: store)
    private var settings: SettingsWindow?
    private var shortcuts: [GlobalShortcut] = []

    /// Set by the app's own restarts (an update, the move to Applications) just before they terminate.
    static var isRelaunching = false
    private var isAskingToQuit = false

    /// Every quit comes through here (the dock's power button, ⌘Q, Settings), so the one question is asked here.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Log out, restart and shut down send a quit event that says why.
        let systemQuit = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
        guard focus.phase.quitNeedsConfirmation(relaunching: Self.isRelaunching, systemQuit: systemQuit) else { return .terminateNow }
        guard !isAskingToQuit else { return .terminateCancel }
        isAskingToQuit = true
        defer { isAskingToQuit = false }
        let alert = NSAlert()
        alert.messageText = "Quit while Focus timer is active?"
        alert.informativeText = "Your active Focus session will be stopped."
        alert.addButton(withTitle: "Quit CatNotch").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate // weak reference, so keep the delegate alive while the app runs
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsWindow.installMainMenu()
        if Self.isHostedTest {
            return
        }
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        let shouldPromptMove = Self.isUITesting ? false : AppInstall.shouldPromptMove(bundleURL: Bundle.main.bundleURL, isDebugBuild: isDebugBuild)
        let resolvedLaunch = LaunchExperience.resolve(data: store.data, shouldPromptMove: shouldPromptMove)
        if resolvedLaunch.markExistingUserCompleted {
            store.update { $0.hasCompletedWelcome = true }
        }
        notch = NotchController(store: store, focus: focus, tasks: tasks, nowPlaying: nowPlaying, agenda: agenda, shelf: shelf, screenshots: screenshots, system: system, usage: usage, claude: claude, update: update, initialLaunchMode: Self.isUITesting ? .idle : resolvedLaunch.mode)
        claude.onUsageTurnEnd = { [weak usage] provider, transcript in usage?.handleTurnEnd(provider, transcriptPath: transcript) }
        if !Self.isUITesting {
            claude.start()
        }
        let settings = SettingsWindow(store: store, focus: focus, agenda: agenda, usage: usage, claude: claude, update: update)
        settings.notchBottom = { [weak self] in self?.notch?.openBottom() }
        self.settings = settings
        if !Self.isUITesting {
            update.startAutomatic()
            if resolvedLaunch.mode != .moveToApplications {
                Task { if await update.showWhatsNewIfUpdated() { settings.show(page: .updates) } }
            }
            shortcuts = [
                GlobalShortcut(id: 1, key: kVK_ANSI_Comma, name: "Cmd+Option+,") { settings.show() },
                GlobalShortcut(id: 2, key: kVK_ANSI_Period, name: "Cmd+Option+.") { [weak self] in self?.notch?.toggleFromKeyboard() },
            ]
        }
        NotificationCenter.default.addObserver(forName: .openSettings, object: nil, queue: .main) { note in
            let page = note.object as? SettingsSection
            MainActor.assumeIsolated { settings.show(page: page) }
        }
    }
}
