import AppKit
import Observation
import CatNotchCore

/// Preserved per-request question draft state so moving the cursor between displays never loses typed answers.
struct ClaudeDraft: Equatable {
    var step: Int = 0
    var picked: [String: [String]] = [:]
    var typed: [String: String] = [:]
}

/// Claude Code's questions for every display's Notch: one hook server, one queue, shared. The Notch shows the first
/// request and its buttons answer it.
@MainActor @Observable
final class ClaudeModel {
    /// Waiting for a click, oldest first.
    private(set) var requests: [ClaudeRequest] = [] {
        didSet {
            let activeIDs = Set(requests.map(\.id))
            if drafts.keys.contains(where: { !activeIDs.contains($0) }) {
                drafts = drafts.filter { activeIDs.contains($0.key) }
            }
            onWaitingChange?()
        }
    }
    /// Preserved response drafts keyed by `ClaudeRequest.id`.
    var drafts: [String: ClaudeDraft] = [:]
    /// Every live session, and the ones hidden from the page until they have news.
    private var all: [ClaudeSession] = []
    private var archived: [String: Double]
    /// Antigravity's conversations, polled from its own database while Antigravity is switched on.
    private var antigravity: [ClaudeSession] = []
    private var antigravityActivity: [String: String] = [:]
    /// Codex's conversations, polled from its own database while Codex is switched on (spec 0052).
    private var codex: [ClaudeSession] = []
    private var codexWorking: [String: String] = [:]
    /// Codex was updated with hook entries it has not trusted yet: Settings says so once.
    private(set) var codexNeedsTrust = false
    /// What the last switch in Settings could not do, in words. Nil when it worked.
    private(set) var problem: String?
    /// The local hook server port (0 when not listening).
    var hookPort: Int { hooks.port }
    /// The saved switches and sounds, per app.
    private(set) var setting: ClaudeHooksSetting
    /// The sessions the AI sessions page shows: Claude Code's, Codex's and Antigravity's (each empty while switched off), not the hidden ones.
    var sessions: [ClaudeSession] {
        let waitingIds = Set(requests.map(\.sessionId))
        let liveCodex = codex.map { s in
            var copy = s
            if waitingIds.contains(s.id) { copy.state = .waiting } else if let activity = codexWorking[s.id] { copy.state = .working; copy.activity = activity }
            return copy
        }
        let liveAntigravity = antigravity.map { s in
            var copy = s
            if waitingIds.contains(s.id) {
                copy.state = .waiting
                copy.activity = ""
            } else if let activity = antigravityActivity[s.id], !activity.isEmpty {
                copy.state = .working
                copy.activity = activity
            }
            return copy
        }
        return ClaudeArchive.visible((all + liveAntigravity + liveCodex).sorted { $0.at > $1.at }, archived: archived)
    }
    /// Nothing can show until one app's prompts are on, so the page says how to turn them on.
    var promptsOff: Bool { !isOn(.claude) && !isOn(.antigravity) && !isOn(.codex) }
    /// The size the AI sessions page asks of the Notch.
    var sessionsContent: CGSize { NotchLayout.claudeSessionsContent(count: sessions.count, promptsOff: promptsOff) }
    /// Where a request came from, as the sessions page badges it. Hidden sessions count too.
    func badge(of request: ClaudeRequest) -> String? {
        switch request.app {
        case .codex: (codex.first { $0.id == request.sessionId }?.source).flatMap { ClaudeSessionsPage.badge[$0] } ?? "Codex"
        case .antigravity: "Antigravity"
        case .claude: (all.first { $0.id == request.sessionId }?.source).flatMap { ClaudeSessionsPage.badge[$0] }
        }
    }
    /// The completion banner currently shown (e.g. "Session finished" or "Sub-agent finished"). Nil: nothing to show.
    private(set) var finished: AgentCompletionBanner? { didSet { onWaitingChange?() } }
    @ObservationIgnored var onWaitingChange: (() -> Void)?
    private var finishedTimer: Task<Void, Never>?
    private var finishedDuration: TimeInterval = 5.0
    private var pollTask: Task<Void, Never>?
    private var finishedHeldDisplays: Set<UInt32> = []
    private var finishedHeld: Bool { !finishedHeldDisplays.isEmpty }
    private let completionCoordinator = AgentCompletionCoordinator()
    /// Legacy global open/shut state; `ClaudeStrip` now uses per-display bindings owned by `NotchModel`.
    /// Retained temporarily until `NotchBody` and `NotchPanel` are migrated in Wave 2B.
    var open = false
    var shut = false
    private let hooks: ClaudeHooks
    private let store: CatNotchStore
    /// The switches being made. Later ones wait for it, so two never bind two ports.
    @ObservationIgnored private(set) var switching: Task<Void, Never>?
    /// Held while it plays, or it can be cut short.
    private var player: NSSound?
    /// The other apps' files this instance reads and writes.
    private let antigravityFile, codexFile, antigravityDB, codexDB: URL
    /// Nil asks with an alert. Tests answer here, and stub opening Codex, so nothing appears on screen.
    @ObservationIgnored var confirmChange: ((Bool, AIApp) -> Bool)?
    @ObservationIgnored var openCodexApp: () -> Bool = {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(toOpen: URL(string: "codex://")!) else { return false }
        return workspace.open(app)
    }

    /// Notifies usage tracking when an AI turn ends (`Stop` hook).
    var onUsageTurnEnd: ((LimitsProvider, String?) -> Void)? {
        get { hooks.onUsageTurnEnd }
        set { hooks.onUsageTurnEnd = newValue ?? { _, _ in } }
    }

    init(store: CatNotchStore, configDir: URL = ClaudeHooks.standardConfigDir(), antigravityFile: URL = AntigravityHooksFile.standard,
         codexFile: URL = CodexHooksFile.standard, codexScript: URL = CodexHooksFile.script,
         antigravityDB: URL = AntigravitySessions.standardDB, codexDB: URL = CodexSessions.home.appendingPathComponent("state_5.sqlite")) {
        self.store = store
        self.antigravityFile = antigravityFile
        self.codexFile = codexFile
        self.antigravityDB = antigravityDB
        self.codexDB = codexDB
        setting = store.data.claudeHooks
        archived = store.data.claudeArchived
        hooks = ClaudeHooks(store: store, configDir: configDir, isTerminalInFront: { source in
            // Claude's own prompt is already in front of you when its terminal is.
            ForegroundState.isTerminalInFront(bundle: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "", for: source)
        }, antigravityFile: antigravityFile, codexFile: codexFile, codexScript: codexScript)
        hooks.onChange = { [weak self] next in
            guard let self else { return }
            if next.first?.id != requests.first?.id { open = false; shut = false }
            requests = next
        }
        hooks.onProblem = { [weak self] message in
            self?.problem = message
        }
        hooks.sessions.onChange = { [weak self] list in self?.all = list }
        hooks.onAntigravityChange = { [weak self] in
            guard let self else { return }
            antigravityActivity = hooks.antigravityActivity
            if antigravityActivity.keys.contains(where: { id in !antigravity.contains(where: { $0.id == id }) }) {
                Task { [weak self] in await self?.refreshAntigravity() }
            }
        }
        hooks.onAntigravityStop = { [weak self] id, parentId, depth, task, project in
            guard let self else { return }
            Task { [weak self] in
                await self?.handleAntigravityStop(id: id, parentId: parentId, depth: depth, task: task, project: project)
                await self?.refreshAntigravity()
            }
        }
        hooks.onCodexChange = { [weak self] in
            guard let self else { return }
            codexWorking = hooks.codexWorking
            codexNeedsTrust = hooks.codexNeedsTrust
            if codexWorking.keys.contains(where: { id in !codex.contains { $0.id == id } }) { Task { [weak self] in await self?.refreshCodex() } }
        }
        syncPolling()
        hooks.onTurnStarted = { [weak self] app, id in
            self?.completionCoordinator.noteTurnStarted(app: app, sessionId: id)
        }
        hooks.onSubagentStart = { [weak self] app, parentId, childId in
            self?.completionCoordinator.recordParent(childId: childId, parentId: parentId, app: app)
        }
        hooks.onCompletion = { [weak self] event in
            self?.handleCompletion(event)
        }
        hooks.onCodexStop = { [weak self] id, transcript, turnId, parentId, task, project in
            guard let self else { return }
            Task { [weak self] in
                await self?.handleCodexStop(id: id, transcript: transcript, turnId: turnId, parentId: parentId, task: task, project: project)
            }
        }
        // Lives as long as the app.
        _ = store.observe { [weak self] data in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setting = data.claudeHooks
                self.archived = data.claudeArchived
                self.syncPolling()
            }
        }
    }

    private func syncPolling() {
        if !setting.antigravity { antigravity = [] }
        if !setting.codex { codex = [] }
        let needsPoll = setting.antigravity || setting.codex
        if needsPoll {
            guard pollTask == nil else { return }
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.refreshAntigravity()
                    await self.refreshCodex()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        } else {
            pollTask?.cancel()
            pollTask = nil
        }
    }

    private func refreshAntigravity() async {
        guard setting.antigravity else { antigravity = []; return }
        let db = antigravityDB
        let list = await Task.detached { AntigravitySessions.read(db) }.value
        guard setting.antigravity else { antigravity = []; return }
        if list != antigravity {
            for done in AntigravitySessions.finished(old: antigravity, new: list) {
                handleCompletion(AgentCompletionEvent(
                    app: .antigravity,
                    providerLabel: "Antigravity",
                    sessionId: done.id,
                    taskName: done.title == done.project ? nil : done.title,
                    projectName: done.project == "Antigravity" ? nil : done.project,
                    dedupKey: done.id,
                    isSubagent: false
                ))
            }
            antigravity = list
        }
    }

    private func refreshCodex() async {
        guard setting.codex else { codex = []; return }
        let keep = Set(codexWorking.keys)
        let db = codexDB
        let list = await Task.detached { CodexSessions.read(db, keep: keep) }.value
        guard setting.codex else { codex = []; return }
        if list != codex { codex = list }
    }

    private func handleAntigravityStop(id: String, parentId: String?, depth: Int?, task: String?, project: String?) async {
        let meta = await Task.detached { AntigravitySessions.metadata(for: id) }.value
        if let ancestors = meta?.ancestors {
            for link in ancestors {
                completionCoordinator.recordParent(childId: link.childId, parentId: link.parentId, app: .antigravity)
            }
        }
        let cached = antigravity.first { $0.id == id }
        let resolvedParent = parentId ?? meta?.parentConversationId
        let isSubagent = (depth ?? meta?.nestingDepth ?? 0) > 0 || resolvedParent != nil
        let resolvedProject = project ?? meta?.project ?? cached?.project
        let cleanProject = (resolvedProject == "Antigravity") ? nil : resolvedProject
        let rawTask = task ?? meta?.title ?? cached?.title
        let cleanTask = (rawTask == cleanProject || rawTask == "Antigravity") ? nil : rawTask

        handleCompletion(AgentCompletionEvent(
            app: .antigravity,
            providerLabel: "Antigravity",
            sessionId: id,
            parentSessionId: resolvedParent,
            taskName: cleanTask,
            projectName: cleanProject,
            dedupKey: id,
            isSubagent: isSubagent
        ))
    }

    private func handleCodexStop(id: String, transcript: String, turnId: String?, parentId: String?, task: String?, project: String?) async {
        let meta = await Task.detached { CodexSessions.metadata(for: id, transcript: transcript) }.value
        if let ancestors = meta?.ancestors {
            for link in ancestors {
                completionCoordinator.recordParent(childId: link.childId, parentId: link.parentId, app: .codex)
            }
        }
        let cached = codex.first { $0.id == id }
        let resolvedParent = parentId ?? meta?.parentThreadId
        let isSubagent = (meta?.isSubagent ?? false) || resolvedParent != nil
        let source = meta?.source ?? cached?.source ?? CodexSessions.source(transcript: transcript)
        let providerLabel = source == .codexCLI ? "Codex CLI" : "Codex"
        let resolvedProject = project ?? meta?.project ?? cached?.project
        let cleanProject = (resolvedProject == "Codex") ? nil : resolvedProject
        let rawTask = task ?? meta?.title ?? cached?.title
        let cleanTask = (rawTask == cleanProject || rawTask == "Codex") ? nil : rawTask

        handleCompletion(AgentCompletionEvent(
            app: .codex,
            providerLabel: providerLabel,
            sessionId: id,
            parentSessionId: resolvedParent,
            taskName: cleanTask,
            projectName: cleanProject,
            dedupKey: turnId,
            isSubagent: isSubagent
        ))
    }

    private func handleCompletion(_ event: AgentCompletionEvent) {
        guard let decision = completionCoordinator.handle(
            event,
            mode: setting.completionMode,
            currentBanner: finished
        ) else { return }
        if let banner = decision.banner {
            finishedDuration = banner.autoDismissAfter
            finished = banner
            startFinishedTimer(duration: banner.autoDismissAfter)
        }
        if decision.playSound {
            play(sound(event.app))
        }
    }

    private func startFinishedTimer(duration: TimeInterval? = nil) {
        finishedTimer?.cancel()
        let seconds = duration ?? finishedDuration
        guard !finishedHeld else { return }
        finishedTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finished = nil
        }
    }

    /// The pointer on the banner on `displayID` pauses its 1 second timer; letting go on all displays restarts it.
    func holdFinished(_ held: Bool, displayID: UInt32) {
        if held {
            finishedHeldDisplays.insert(displayID)
            finishedTimer?.cancel()
        } else {
            finishedHeldDisplays.remove(displayID)
            if finishedHeldDisplays.isEmpty, finished != nil {
                startFinishedTimer()
            }
        }
    }

    /// Convenience overload for callers without a display ID.
    func holdFinished(_ on: Bool) {
        holdFinished(on, displayID: 0)
    }

    /// Clears all hook and finished-banner holds for a disconnected display.
    func clearHolds(displayID: UInt32) {
        hooks.clearHolds(displayID: displayID)
        holdFinished(false, displayID: displayID)
    }

    /// Re-starts the local hook listener on system wake if it stopped.
    func ensureListenerRunningOnWake() {
        if hooks.port == 0 {
            start()
        }
    }

    /// Dismisses the finished banner immediately (e.g., on Escape).
    func dismissFinished() {
        finishedTimer?.cancel()
        finishedHeldDisplays.removeAll()
        finished = nil
    }

    /// The Claude page was looked at: "Done" rows go back to idle.
    func markSeen() { hooks.sessions.markSeen() }

    func isOn(_ app: AIApp) -> Bool {
        switch app { case .claude: setting.enabled; case .antigravity: setting.antigravity; case .codex: setting.codex }
    }

    func sound(_ app: AIApp) -> String? {
        switch app { case .claude: setting.sound; case .antigravity: setting.antigravitySound; case .codex: setting.codexSound }
    }

    /// Settings' sound picker; the pick plays once, so you hear it.
    func setSound(_ app: AIApp, _ name: String?) {
        store.update {
            switch app { case .claude: $0.claudeHooks.sound = name; case .antigravity: $0.claudeHooks.antigravitySound = name; case .codex: $0.claudeHooks.codexSound = name }
        }
        play(name, interrupt: true)
    }

    private func play(_ name: String?, interrupt: Bool = false) {
        guard let name, let url = ClaudeSounds.url(name) else { return }
        if !interrupt, player?.isPlaying == true { return }
        player?.stop()
        player = NSSound(contentsOf: url, byReference: true)
        player?.play()
    }

    /// At launch: a saved "on" starts the server and points the hook entries at the live port.
    func start() {
        Task {
            await hooks.start()
            codexNeedsTrust = hooks.codexNeedsTrust
        }
    }

    /// The Claude settings file path this instance uses, abbreviated for display.
    var settingsFileDisplay: String {
        (hooks.configDir.appendingPathComponent("settings.json").path as NSString).abbreviatingWithTildeInPath
    }

    private func file(_ app: AIApp) -> String {
        let url = switch app {
        case .claude: hooks.configDir.appendingPathComponent("settings.json")
        case .antigravity: antigravityFile
        case .codex: codexFile
        }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }

    /// Never changes another app's file without a yes.
    private func confirm(_ on: Bool, _ app: AIApp) -> Bool {
        if let confirmChange { return confirmChange(on, app) }
        let alert = NSAlert()
        alert.messageText = on ? "Add CatNotch's hook to \(file(app))?" : "Remove CatNotch's hook from \(file(app))?"
        alert.informativeText = on
            ? "CatNotch adds one entry so this app's prompts can reach the Notch. Everything else in the file stays as it is."
            : "Only CatNotch's entry is removed. Everything else in the file stays as it is."
        if on && app == .codex {
            alert.messageText = "Add CatNotch’s hooks to \(file(app))?"
            alert.informativeText = "CatNotch will install hooks for sessions, approvals, questions and finished alerts, then open Codex. Review and trust them under Settings › Hooks."
        } else if app == .codex {
            alert.messageText = "Remove CatNotch’s hooks from \(file(app))?"
            alert.informativeText = "CatNotch will remove all of its Codex hooks."
        }
        alert.addButton(withTitle: on ? (app == .codex ? "Allow" : "Add") : "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Setup's ticks: switches every app that differs from `wanted`.
    func setPrompts(matching wanted: Set<AIApp>) {
        setPrompts(AIApp.allCases.filter { isOn($0) != wanted.contains($0) }.map { ($0, wanted.contains($0)) })
    }

    /// Settings' prompts switch for one app.
    func setPrompts(_ app: AIApp, _ on: Bool) { setPrompts([(app, on)]) }

    /// Asks about every change first (never changes another app's file without a yes), then makes them one at a time, so
    /// none is dropped and no alert ends up behind Codex, which is opened last.
    private func setPrompts(_ changes: [(app: AIApp, on: Bool)]) {
        problem = nil
        let agreed = changes.filter { confirm($0.on, $0.app) }
        guard !agreed.isEmpty else { return }
        let earlier = switching
        switching = Task {
            await earlier?.value
            // Kept aside until the end: the next app's success would clear an earlier app's error.
            var failed: [String] = []
            var reviewCodex = false
            for (app, on) in agreed {
                let name = file(app)
                guard on else {
                    let ok = switch app { case .claude: hooks.disable(); case .antigravity: hooks.disableAntigravity(); case .codex: hooks.disableCodex() }
                    if !ok { failed.append("Could not remove CatNotch's hook from \(name).") }
                    continue
                }
                let result = switch app { case .claude: await hooks.enable(); case .antigravity: await hooks.enableAntigravity(); case .codex: await hooks.enableCodex() }
                switch result {
                case .ok: if app == .codex { reviewCodex = true }
                case .port: failed.append("No free port to listen on for \(app.label).")
                case .invalid: failed.append("\(name) is not valid JSON, so it was left alone. Fix it, then switch this on again.")
                case .write: failed.append("Could not write \(name).")
                }
            }
            if reviewCodex {
                openCodexForHookReview()
                if let problem { failed.append(problem) }
            }
            if !failed.isEmpty { problem = failed.joined(separator: "\n") }
        }
    }

    func openCodexForHookReview() {
        problem = nil
        codexNeedsTrust = false
        hooks.codexTrustSeen()
        guard openCodexApp() else {
            problem = "Could not open Codex. Review CatNotch’s hooks in Codex Settings › Hooks or run /hooks in the Codex CLI."
            return
        }
    }

    /// The × on a row: hidden until the session has news.
    func archive(_ id: String) {
        archived = ClaudeArchive.archiving(id, in: archived, now: Date())
        store.update { $0.claudeArchived = archived }
    }

    /// The button on a row: brings forward the app that owns the session (VS Code, the terminal).
    func focus(_ id: String) {
        if codex.contains(where: { $0.id == id }) { return openCodex(id) }
        if antigravity.contains(where: { $0.id == id }) {
            if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") { NSWorkspace.shared.open(app) }
            return
        }
        guard let pid = hooks.sessions.pid(of: id) else { return }
        Task.detached {
            let ps = Self.processes()
            guard let path = ClaudeFocus.appPath(pid: pid, ps: ps) else { return }
            await MainActor.run { _ = NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
    }

    private nonisolated static func processes() -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axo", "pid=,ppid=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return "" }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        task.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Opens a Codex session in the Codex app, or just the app when the link does not open.
    private func openCodex(_ id: String) {
        let workspace = NSWorkspace.shared
        if let link = URL(string: "codex://threads/\(id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id)"), workspace.open(link) { return }
        if let app = workspace.urlForApplication(withBundleIdentifier: "com.openai.codex") { workspace.open(app) }
    }

    /// Returns the draft for `id`, or a fresh default draft if none exists yet.
    func draft(for id: String) -> ClaudeDraft {
        drafts[id] ?? ClaudeDraft()
    }

    /// Mutates the draft for `id` in place, creating an entry if needed.
    func updateDraft(for id: String, _ mutate: (inout ClaudeDraft) -> Void) {
        var entry = drafts[id] ?? ClaudeDraft()
        mutate(&entry)
        drafts[id] = entry
    }

    @discardableResult
    func answer(_ id: String, _ choice: ClaudeChoice) -> Bool {
        let request = requests.first { $0.id == id }
        let accepted = hooks.answer(id, choice)
        if accepted {
            drafts.removeValue(forKey: id)
            // "Ask in Codex" / "Answer in Codex": take the user there.
            if choice == .pass, let request, request.app == .codex { openCodex(request.sessionId) }
        }
        return accepted
    }
    /// The pointer on a request, or an answer being typed, pauses its 60 second timer.
    func hold(_ id: String, _ on: Bool, _ why: ClaudeHooks.Hold, displayID: UInt32 = 0) {
        hooks.hold(id, on, why, displayID: displayID)
    }
}
