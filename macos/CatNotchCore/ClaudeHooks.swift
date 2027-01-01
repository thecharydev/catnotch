import Foundation
import Network
import os

private let claudeLogger = Logger(subsystem: "com.thecharydev.catnotch", category: "claude")

/// Claude Code on the Notch: when Claude wants to run a tool, or asks a question, its hooks call this small
/// server and the Notch shows it. The click comes back as the hook's reply. Anything that goes wrong (no answer
/// in 60 s, the app closed, a bad request) is an empty reply or none, and Claude then shows its own prompt,
/// so this can never leave a session stuck.
///
/// Only 127.0.0.1, only POST, only with the secret token, so nothing else on the machine (or a web page)
/// can approve a command. Use it from the main actor.
public struct ClaudeQuestion: Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public var label: String
        public var description: String
    }
    public var question: String
    public var header: String
    public var multiSelect: Bool
    public var options: [Option]
}

/// What the Notch is shown. Never the open connection.
public struct ClaudeRequest: Equatable, Identifiable, Sendable {
    public enum Kind: Equatable, Sendable {
        case permission(tool: String, text: String)
        case question([ClaudeQuestion])
    }
    public var id: String
    public var sessionId: String
    /// The folder name Claude is working in.
    public var project: String
    public var kind: Kind
    /// A permission Claude offered "always allow" rules for. The rules themselves stay in the server.
    public var always = false
    /// Which app asked: Claude Code, Antigravity (spec 0048) or Codex.
    public var app: AIApp = .claude
}

public enum AIApp: String, CaseIterable, Hashable, Sendable {
    case claude, antigravity, codex

    public var label: String {
        switch self {
        case .claude: "Claude"
        case .antigravity: "Antigravity"
        case .codex: "Codex"
        }
    }
}

/// A click on a request. Only these shapes ever reach Claude.
public enum ClaudeChoice: Equatable, Sendable {
    case allow, deny
    /// Allow, and keep the rule Claude suggested so it does not ask again. Only for a request that came with one.
    case always
    /// Back to Claude's own prompt in the terminal.
    case pass
    /// The chosen labels (or typed text) per question text.
    case answers([String: [String]])
}

/// A flag only the main queue touches (the listener's handlers run there).
private final class Once: @unchecked Sendable { var done = false }

@MainActor
public final class ClaudeHooks {
    public enum Enabled: Equatable, Sendable { case ok, port, invalid, write }

    private let store: CatNotchStore
    public let configDir: URL
    private let isTerminalInFront: (ClaudeSource) -> Bool
    private let fallThrough: TimeInterval
    /// Antigravity's global `hooks.json`.
    private let antigravityFile: URL
    /// Codex's `hooks.json`, and the script its entry runs.
    private let codexFile: URL
    private let codexScript: URL
    /// Every live session, from the reporting events and Claude's own files (spec 0033).
    public let sessions: ClaudeSessions
    private var scanning: Task<Void, Never>?
    private var listener: NWListener?
    private var restartTask: Task<Void, Never>?
    private var restartGeneration = 0
    private var listenerFailures = 0
    private static let maxListenerRestarts = 3
    private var waiting: [Waiting] = []
    /// Connections still sending their request, so a silent one can be dropped.
    private var reading: Set<ObjectIdentifier> = []

    private struct HoldKey: Hashable {
        var kind: Hold
        var displayID: UInt32
    }

    private struct Waiting {
        var view: ClaudeRequest
        var connection: NWConnection
        var timer: Task<Void, Never>?
        var held: Set<HoldKey> = []
        /// Claude's `permission_suggestions`, handed back as `updatedPermissions` for `.always`.
        var suggestions: [Any] = []
        /// What a finished tool must match to drop this request: `tool_use_id` for a question, tool and input for a permission.
        var toolUseId = ""
        var tool = ""
        var input = ""
        /// The reply that hands the call back unanswered: empty for Claude, `allow` (its own policy decides) for Antigravity.
        var none: [String: Any] = [:]
    }

    /// Why the 60 s timer is off: an answer is being typed, or the pointer is on the request.
    public enum Hold: Hashable, Sendable { case typing, hover }

    private static let maxBody = 1_000_000
    private static let maxWaiting = 20
    private static let maxSuggestions = 10

    /// The requests waiting for a click, oldest first.
    public var requests: [ClaudeRequest] { waiting.map(\.view) + notices.map(\.view) }
    /// Called with the queue whenever it changes.
    public var onChange: ([ClaudeRequest]) -> Void = { _ in }
    /// Called with the session id and title (spec 0042) when a turn ends (`Stop` on a session that was working), unless that
    /// session's terminal is in front: the moment for the banner and the sound (spec 0040).
    public var onTurnEnd: (_ id: String, _ title: String) -> Void = { _, _ in }
    /// Latest Antigravity tool activity per conversation id, from `PreToolUse` / `PostToolUse` / `Stop`.
    public private(set) var antigravityActivity: [String: String] = [:]
    /// Called when Antigravity hook activity changes, or when an Antigravity `Stop` event arrives.
    public var onAntigravityChange: () -> Void = {}
    public var onAntigravityTurnEnd: (_ id: String) -> Void = { _ in }
    /// Called with the session id when a Codex turn ends (`Stop`), unless the window showing that session is in front.
    public var onCodexTurnEnd: (_ id: String) -> Void = { _ in }
    /// Structured completion event emitted for any provider (parent or sub-agent).
    public var onCompletion: (_ event: AgentCompletionEvent) -> Void = { _ in }
    /// Emitted when a provider starts a new turn, so fallback deduplication resets.
    public var onTurnStarted: (_ app: AIApp, _ sessionId: String) -> Void = { _, _ in }
    /// Emitted when a sub-agent starts under a parent session.
    public var onSubagentStart: (_ app: AIApp, _ parentId: String, _ childId: String) -> Void = { _, _, _ in }
    /// Emitted when an Antigravity `Stop` hook includes optional hierarchy metadata.
    public var onAntigravityStop: (_ id: String, _ parentId: String?, _ nestingDepth: Int?, _ taskName: String?, _ projectName: String?) -> Void = { _, _, _, _, _ in }
    /// Emitted when a Codex `Stop` hook fires with transcript and optional hierarchy metadata.
    public var onCodexStop: (_ id: String, _ transcript: String, _ turnId: String?, _ parentId: String?, _ taskName: String?, _ projectName: String?) -> Void = { _, _, _, _, _, _ in }
    /// Called on `Stop` for any provider (with optional transcript path for Codex), even when its window is in front.
    public var onUsageTurnEnd: (_ provider: LimitsProvider, _ transcriptPath: String?) -> Void = { _, _ in }
    /// Codex sessions running a turn, and what each is doing now ("" while it thinks), from its hooks (spec 0052).
    public private(set) var codexWorking: [String: String] = [:]
    public var onCodexChange: () -> Void = {}
    /// Codex questions (`request_user_input`), shown but answered in Codex: a hook cannot answer them.
    private var notices: [(view: ClaudeRequest, toolUseId: String)] = []
    /// Codex was switched on, and this launch added hook entries it has not trusted yet.
    public private(set) var codexNeedsTrust = false
    public func codexTrustSeen() { codexNeedsTrust = false }
    /// The live port, 0 while not running.
    public private(set) var port = 0
    public var isRunning: Bool { port != 0 }
    /// Non-nil when the server could not start, stopped unexpectedly, or failed to sync hook files.
    public private(set) var problem: String?
    /// Called whenever `problem` changes.
    public var onProblem: ((String?) -> Void)?

    private func setProblem(_ message: String?) {
        guard problem != message else { return }
        problem = message
        onProblem?(message)
    }

    public init(store: CatNotchStore, configDir: URL, isTerminalInFront: @escaping (ClaudeSource) -> Bool = { _ in false }, fallThrough: TimeInterval = 60,
                antigravityFile: URL = AntigravityHooksFile.standard, codexFile: URL = CodexHooksFile.standard, codexScript: URL = CodexHooksFile.script) {
        self.store = store
        self.antigravityFile = antigravityFile
        self.codexFile = codexFile
        self.codexScript = codexScript
        self.configDir = configDir
        self.isTerminalInFront = isTerminalInFront
        self.fallThrough = fallThrough
        sessions = ClaudeSessions(configDir: configDir)
    }

    /// Claude's config folder: `CLAUDE_CONFIG_DIR`, else `~/.claude`.
    public static func standardConfigDir(environment: [String: String] = ProcessInfo.processInfo.environment,
                                         home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        if let raw = environment["CLAUDE_CONFIG_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if raw == "~" { return home }
            if raw.hasPrefix("~/") { return home.appendingPathComponent(String(raw.dropFirst(2))) }
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
        }
        return home.appendingPathComponent(".claude")
    }

    private var settingsFile: URL { configDir.appendingPathComponent("settings.json") }
    private var setting: ClaudeHooksSetting { store.data.claudeHooks }

    // MARK: Server

    /// Listens on `first`, or the next free port (20 tries). Returns the port, or 0.
    private func listen(from first: Int) async -> Int {
        for candidate in first..<(first + 20) where candidate <= 65535 {
            guard let found = await bind(candidate) else { continue }
            listener = found
            return candidate
        }
        return 0
    }

    private func bind(_ port: Int) async -> NWListener? {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(port))!)
        guard let listener = try? NWListener(using: params) else { return nil }
        listener.newConnectionHandler = { [weak self] connection in MainActor.assumeIsolated { self?.accept(connection) } }
        let ready: Bool = await withCheckedContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready: once.done = true; continuation.resume(returning: true)
                case .failed, .cancelled: once.done = true; continuation.resume(returning: false)
                default: break
                }
            }
            listener.start(queue: .main)
        }
        if !ready { listener.cancel(); return nil }
        // A listener that dies later must not leave `port` set: the hooks would then fail silently.
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard case .failed = state else { return }
            MainActor.assumeIsolated { if let self, self.listener === listener { self.handleListenerFailure() } }
        }
        return listener
    }

    /// Stops the dead listener, surfaces the problem, and attempts a bounded restart if any hook provider is enabled.
    func handleListenerFailure() {
        let shouldRestart = setting.enabled || setting.antigravity || setting.codex
        stop(resetFailures: false, clearProblem: !shouldRestart)
        guard shouldRestart else { return }
        listenerFailures += 1
        guard listenerFailures <= Self.maxListenerRestarts else {
            claudeLogger.error("Claude hook listener failed \(self.listenerFailures, privacy: .public) times; stopping retries")
            setProblem("Hook server stopped unexpectedly. Toggle hooks off and on to retry.")
            return
        }
        claudeLogger.error("Claude hook listener failed; attempting restart (\(self.listenerFailures, privacy: .public)/\(Self.maxListenerRestarts, privacy: .public))")
        setProblem("Hook server stopped unexpectedly. Restarting…")
        restartGeneration += 1
        let gen = restartGeneration
        restartTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.start()
            if self.restartGeneration == gen { self.restartTask = nil }
        }
    }

    private func stop(resetFailures: Bool = true, clearProblem: Bool = true) {
        restartGeneration += 1
        restartTask?.cancel()
        restartTask = nil
        if resetFailures { listenerFailures = 0 }
        // Quitting answers everything empty, so no Claude session is left waiting.
        for item in waiting { leave(item.view.id).map { reply($0.connection, $0.none) } }
        listener?.cancel()
        listener = nil
        port = 0
        scanning?.cancel()
        scanning = nil
        sessions.clear()
        antigravityActivity = [:]
        notices = []
        codexWorking = [:]
        if clearProblem { setProblem(nil) }
    }

    /// Looks at Claude's session files now and every 5 s, for as long as the server runs.
    private func startScanning() {
        scanning?.cancel()
        scanning = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                self?.sessions.scan()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: HTTP

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        let key = ObjectIdentifier(connection)
        reading.insert(key)
        read(connection, Data())
        // Whoever has not finished asking after 10 s is dropped; a request we hold has left `reading` by then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            MainActor.assumeIsolated { if self?.reading.remove(key) != nil { connection.cancel() } }
        }
    }

    private func read(_ connection: NWConnection, _ have: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            MainActor.assumeIsolated {
                guard let self, self.reading.contains(ObjectIdentifier(connection)) else { return }
                var buffer = have
                if let data { buffer.append(data) }
                if error != nil || (complete && !self.consume(connection, buffer)) { return connection.cancel() }
                if !complete, !self.consume(connection, buffer) { self.read(connection, buffer) }
            }
        }
    }

    /// Looks at what has arrived. True once the request has been dealt with, false if more is needed.
    private func consume(_ connection: NWConnection, _ buffer: Data) -> Bool {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 65536 { refuse(connection, 431) }
            return buffer.count > 65536
        }
        let lines = String(decoding: buffer[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else { refuse(connection, 400); return true }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        // The gate, in order, before any body is read.
        if headers["host"] != "127.0.0.1:\(port)" { refuse(connection, 403); return true }
        if first[0] != "POST" { refuse(connection, 405); return true }
        if !tokenOK(headers["authorization"]) { refuse(connection, 401); return true }
        let route = first[1].hasPrefix("/desknotch/") ? String(first[1].dropFirst("/desknotch/".count)) : ""
        guard ["permission", "question", "event", "antigravity", "codex"].contains(route) else { refuse(connection, 404); return true }
        guard let length = Int(headers["content-length"] ?? "0"), length >= 0 else { refuse(connection, 400); return true }
        if length > Self.maxBody { refuse(connection, 413); return true }

        let body = buffer[end.upperBound...]
        if body.count < length { return false }
        reading.remove(ObjectIdentifier(connection))
        let json = (try? JSONSerialization.jsonObject(with: body.prefix(length))) as? [String: Any]
        if route == "codex" {
            guard let json, setting.codex else { reply(connection, [:]); return true }
            if json["hook_event_name"] as? String == "PermissionRequest" { add("permission", json, connection, app: .codex) } else { reply(connection, [:]); codexEvent(json) }
            return true
        }
        if route == "antigravity" {
            if let json, setting.antigravity { addAntigravity(json, connection) } else { reply(connection, Self.agyNone) }
            return true
        }
        guard let json, route != "event" else {
            reply(connection, [:]) // reports never wait, and a body we cannot read gets Claude's own prompt
            if let json { handleClaudeReportingEvent(json) }
            return true
        }
        add(route, json, connection)
        return true
    }

    private func tokenOK(_ header: String?) -> Bool {
        guard !setting.token.isEmpty, let header else { return false }
        let want = Array("Bearer \(setting.token)".utf8), got = Array(header.utf8)
        guard want.count == got.count else { return false }
        return zip(want, got).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0 // the same time whatever the guess
    }

    private static func projectName(from path: String) -> String? {
        guard !path.isEmpty else { return nil }
        let folder = URL(fileURLWithPath: path).lastPathComponent
        return (folder.isEmpty || folder == "/") ? nil : folder
    }

    private func handleClaudeReportingEvent(_ json: [String: Any]) {
        let event = Self.text(json["hook_event_name"], max: 40)
        let id = Self.text(json["session_id"], max: 100)
        if event == "PostToolUse" { dropAnswered(json) }
        if event == "UserPromptSubmit" || event == "PreToolUse", !id.isEmpty {
            onTurnStarted(.claude, id)
        }
        if event == "SubagentStart" {
            let agentId = Self.text(json["agent_id"], max: 100)
            if !id.isEmpty, !agentId.isEmpty {
                onSubagentStart(.claude, id, agentId)
            }
            return
        }
        if event == "SubagentStop" {
            let transcript = Self.text(json["transcript_path"], max: 1000)
            let source = sourceOf(transcript: transcript)
            guard !isTerminalInFront(source) else { return }
            let agentId = Self.text(json["agent_id"], max: 100)
            let agentType = Self.text(json["agent_type"], max: 120)
            let project = Self.projectName(from: Self.text(json["cwd"], max: 1000))
            let providerLabel = Self.claudeProviderLabel(source)
            let dedup = agentId.isEmpty ? nil : "subagent:\(id):\(agentId)"
            claudeLogger.info("Claude SubagentStop: session=\(id, privacy: .public) agent=\(agentId, privacy: .public)")
            onCompletion(AgentCompletionEvent(
                app: .claude,
                providerLabel: providerLabel,
                sessionId: agentId.isEmpty ? id : agentId,
                parentSessionId: id.isEmpty ? nil : id,
                agentId: agentId.isEmpty ? nil : agentId,
                taskName: agentType.isEmpty ? nil : agentType,
                projectName: project,
                dedupKey: dedup,
                isSubagent: true
            ))
            return
        }
        if event == "Stop" { onUsageTurnEnd(.claude, nil) }
        let transcript = Self.text(json["transcript_path"], max: 1000)
        let source = sourceOf(transcript: transcript)
        if ClaudeSettingsFile.reporting.contains(event), sessions.seen(json), !isTerminalInFront(source) {
            let session = sessions.list.first { $0.id == id }
            let title = session?.title ?? "Claude"
            let parentId = Self.text(json["parent_session_id"], max: 100)
            let agentId = Self.text(json["agent_id"], max: 100)
            let agentTranscript = Self.text(json["agent_transcript_path"], max: 1000)
            let isSubagentTranscript = !agentTranscript.isEmpty || transcript.contains("/subagents/")
            let isSubagent = !parentId.isEmpty || !agentId.isEmpty || isSubagentTranscript
            let project = session?.project ?? Self.projectName(from: Self.text(json["cwd"], max: 1000))
            claudeLogger.info("Claude Stop: session=\(id, privacy: .public) subagent=\(isSubagent, privacy: .public)")
            onTurnEnd(id, title)
            onCompletion(AgentCompletionEvent(
                app: .claude,
                providerLabel: Self.claudeProviderLabel(source),
                sessionId: id,
                parentSessionId: parentId.isEmpty ? nil : parentId,
                agentId: agentId.isEmpty ? nil : agentId,
                taskName: title == project ? nil : title,
                projectName: project,
                isSubagent: isSubagent
            ))
        }
    }

    private static func claudeProviderLabel(_ source: ClaudeSource) -> String {
        switch source {
        case .cli: "Claude CLI"
        case .vscode: "VS Code"
        default: "Claude"
        }
    }

    private static let reasons = [400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 413: "Payload Too Large", 431: "Request Header Fields Too Large"]

    /// Closes the connection after sending `head` and `body`.
    private func finish(_ connection: NWConnection, _ head: String, _ body: Data, linger: Bool) {
        reading.remove(ObjectIdentifier(connection))
        let data = Data((head + "\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n").utf8) + body
        connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            MainActor.assumeIsolated {
                guard linger else { return connection.cancel() }
                self?.drain(connection)
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
            }
        })
    }

    private func reply(_ connection: NWConnection, _ body: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: body, options: .withoutEscapingSlashes)) ?? Data("{}".utf8)
        finish(connection, "HTTP/1.1 200 OK\r\nContent-Type: application/json", data, linger: false)
    }

    private func refuse(_ connection: NWConnection, _ status: Int) {
        finish(connection, "HTTP/1.1 \(status) \(Self.reasons[status] ?? "Error")", Data(), linger: true)
    }

    /// Lets the unread rest of a refused request go by, so the sender sees the status, not a reset.
    private func drain(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] _, _, complete, error in
            MainActor.assumeIsolated { if complete || error != nil { connection.cancel() } else { self?.drain(connection) } }
        }
    }

    // MARK: Requests

    private static func text(_ value: Any?, max: Int = 500) -> String { (value as? String).map { String($0.prefix(max)) } ?? "" }

    /// The line a permission shows: the command, the file, or the input cut short.
    private static func describe(_ tool: String, _ input: [String: Any]) -> String {
        // Codex's patch is in `command` too.
        if tool == "Bash" || tool == "apply_patch", let command = input["command"] as? String { return String(command.prefix(20_000)) }
        if let file = input["file_path"] as? String { return file }
        if let file = input["notebook_path"] as? String { return file }
        let json = (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return String(json.prefix(300))
    }

    private static func questions(_ input: [String: Any]) -> [ClaudeQuestion] {
        (input["questions"] as? [[String: Any]] ?? []).prefix(8).map { q in
            let multi = (q["multiSelect"] as? Bool == true) || (q["is_multi_select"] as? Bool == true) || (q["isMultiSelect"] as? Bool == true)
            let rawOptions = q["options"] as? [Any] ?? []
            let options: [ClaudeQuestion.Option] = rawOptions.prefix(12).compactMap { item in
                if let label = item as? String {
                    let trimmed = text(label, max: 200)
                    return trimmed.isEmpty ? nil : .init(label: trimmed, description: "")
                }
                if let dict = item as? [String: Any] {
                    let label = text(dict["label"], max: 200)
                    return label.isEmpty ? nil : .init(label: label, description: text(dict["description"], max: 400))
                }
                return nil
            }
            return ClaudeQuestion(question: text(q["question"]), header: text(q["header"], max: 60), multiSelect: multi, options: options)
        }
    }

    private static func validatedAnswers(_ given: [String: [String]], for questions: [ClaudeQuestion]) -> [String: String]? {
        // A label or typed text, either way a non empty string; several only on a multi select.
        var chosen: [String: String] = [:]
        for q in questions {
            let picked = (given[q.question] ?? []).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000)) }
            if picked.isEmpty || picked.contains(where: \.isEmpty) || (!q.multiSelect && picked.count > 1) { return nil }
            chosen[q.question] = picked.joined(separator: ", ")
        }
        return chosen
    }

    /// Where the session runs, read from its transcript (CLI or VS Code), so the terminal rule can tell them apart.
    private func sourceOf(transcript path: String) -> ClaudeSource {
        let projects = configDir.appendingPathComponent("projects").resolvingSymlinksInPath().path + "/"
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard !path.isEmpty, file.path.hasPrefix(projects), let handle = try? FileHandle(forReadingFrom: file) else { return .unknown }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 65536)) ?? Data(), as: UTF8.self)
        guard let key = head.range(of: "\"entrypoint\":\"") else { return .unknown }
        switch head[key.upperBound...].prefix(while: { $0 != "\"" }) {
        case "cli": return .cli
        case "claude-vscode": return .vscode
        default: return .unknown
        }
    }

    private func add(_ route: String, _ body: [String: Any], _ connection: NWConnection, app: AIApp = .claude) {
        let input = body["tool_input"] as? [String: Any] ?? [:]
        let tool = Self.text(body["tool_name"], max: 80)
        // A question reaches us on its own route; the permission route must not show it twice.
        if (route == "permission" && tool == "AskUserQuestion") || waiting.count + notices.count >= Self.maxWaiting { return reply(connection, [:]) }

        let kind: ClaudeRequest.Kind
        if route == "permission" {
            kind = .permission(tool: tool.isEmpty ? "Tool" : tool, text: Self.describe(tool, input))
        } else {
            let questions = Self.questions(input)
            if questions.isEmpty || questions.contains(where: { $0.options.isEmpty }) { return reply(connection, [:]) }
            kind = .question(questions)
        }
        if app == .claude { sessions.seen(body) } // the sessions page lists Claude Code's only
        // You are already in the window where Claude is asking: its own prompt is in front of you.
        if app == .claude, isTerminalInFront(sourceOf(transcript: Self.text(body["transcript_path"], max: 1000))) { return reply(connection, [:]) }
        // The Codex CLI shows its own prompt in its terminal; the desktop app's approvals always come to the Notch.
        if app == .codex, CodexSessions.source(transcript: Self.text(body["transcript_path"], max: 1000), home: codexFile.deletingLastPathComponent()) == .codexCLI,
           isTerminalInFront(.codexCLI) { return reply(connection, [:]) }

        let id = UUID().uuidString.lowercased()
        let project = URL(fileURLWithPath: Self.text(body["cwd"], max: 1000)).lastPathComponent
        // Codex fails closed on `updatedPermissions`, so it never gets "always allow".
        let suggestions = route == "permission" && app == .claude ? Array((body["permission_suggestions"] as? [Any] ?? []).prefix(Self.maxSuggestions)) : []
        let fallback = app == .codex ? "Codex" : "Claude"
        let view = ClaudeRequest(id: id, sessionId: Self.text(body["session_id"], max: 100), project: project.isEmpty || project == "/" ? fallback : project, kind: kind, always: !suggestions.isEmpty, app: app)
        var item = Waiting(view: view, connection: connection, timer: timer(id), suggestions: suggestions)
        item.tool = tool
        if route == "permission" { item.input = Self.canonical(input) } else { item.toolUseId = Self.text(body["tool_use_id"], max: 100) }
        waiting.append(item)
        watch(connection, id)
        changed()
    }

    static let agyNone: [String: Any] = ["decision": "allow"]
    static let agyAsk: [String: Any] = ["decision": "ask"]
    static let agyWait: TimeInterval = 30
    /// The Antigravity tools held for a click: commands and file changes. The documented names, then the older names its
    /// language server still knows. ponytail: a guessed list; the log line below names any tool that should join it.
    static let agyHeld: Set<String> = ["run_command", "send_command_input", "write_file", "edit_file", "write_to_file", "replace_file_content", "multi_replace_file_content", "code_action", "file_change"]
    static let agyQuestionTools: Set<String> = ["ask_question", "AskUserQuestion"]

    private static func agyText(tool: String, args: [String: Any]) -> String {
        if let cmd = (args["CommandLine"] as? String) ?? (args["commandLine"] as? String) ?? (args["command"] as? String) {
            return String(cmd.prefix(20_000))
        }
        if let path = (args["Path"] as? String) ?? (args["path"] as? String) ?? (args["TargetFile"] as? String) ?? (args["targetFile"] as? String) ?? (args["file_path"] as? String) {
            return path
        }
        if let input = (args["Input"] as? String) ?? (args["input"] as? String) {
            return String(input.prefix(20_000))
        }
        return describe(tool, args)
    }

    private static func agyActivity(tool: String, args: [String: Any]) -> String {
        let raw: String? = switch tool {
        case "run_command": (args["CommandLine"] as? String) ?? (args["commandLine"] as? String)
        case "send_command_input": (args["Input"] as? String) ?? (args["input"] as? String)
        case "read_file", "write_file", "edit_file", "write_to_file", "replace_file_content", "multi_replace_file_content", "view_file", "view_file_outline", "view_code_item":
            ((args["Path"] as? String) ?? (args["path"] as? String) ?? (args["TargetFile"] as? String) ?? (args["targetFile"] as? String))
                .map { URL(fileURLWithPath: $0).lastPathComponent }
        case "grep_search", "find_by_name": (args["Query"] as? String) ?? (args["Pattern"] as? String)
        case "search_web": args["query"] as? String
        default: nil
        }
        let detail = raw.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.flatMap { $0.isEmpty ? nil : $0 }
        return String((detail.map { "\(tool): \($0)" } ?? tool).prefix(100))
    }

    /// An Antigravity hook: `PreToolUse` holds commands, file changes and `ask_question` for a click, while `PostToolUse`
    /// and `Stop` update live session activity and announce finished turns.
    /// Never skipped for Antigravity in front: you are in it while its agent works, and the Notch is the point.
    private func addAntigravity(_ body: [String: Any], _ connection: NWConnection) {
        let event = Self.text(body["hookEventName"], max: 40)
        let convId = Self.text(body["conversationId"], max: 100)
        if event == "Stop" {
            reply(connection, [:])
            onUsageTurnEnd(.antigravity, nil)
            if !convId.isEmpty {
                antigravityActivity[convId] = nil
                onAntigravityChange()
                onAntigravityTurnEnd(convId)
                let parentRaw = Self.text(body["parentConversationId"] ?? body["parent_conversation_id"], max: 100)
                let depth = (body["nestingDepth"] as? Int) ?? (body["nesting_depth"] as? Int)
                let task = Self.text(body["agentName"] ?? body["taskName"], max: 120)
                let cwd = Self.text(body["cwd"], max: 1000)
                let folder = cwd.isEmpty ? ((body["workspacePaths"] as? [String])?.first ?? "") : cwd
                onAntigravityStop(
                    convId,
                    parentRaw.isEmpty ? nil : parentRaw,
                    depth,
                    task.isEmpty ? nil : task,
                    Self.projectName(from: folder)
                )
            }
            return
        }
        if event == "PostToolUse" {
            reply(connection, [:])
            if !convId.isEmpty {
                antigravityActivity[convId] = nil
                onAntigravityChange()
            }
            return
        }
        let call = body["toolCall"] as? [String: Any] ?? [:]
        let tool = Self.text(call["name"], max: 80), args = call["args"] as? [String: Any] ?? [:]
        claudeLogger.info("Antigravity hook: \(tool, privacy: .public)")
        if !convId.isEmpty && !tool.isEmpty {
            onTurnStarted(.antigravity, convId)
            antigravityActivity[convId] = Self.agyActivity(tool: tool, args: args)
            onAntigravityChange()
        }
        let folder = Self.text(body["cwd"], max: 1000).isEmpty ? ((body["workspacePaths"] as? [String])?.first ?? "") : Self.text(body["cwd"], max: 1000)
        let project = URL(fileURLWithPath: folder).lastPathComponent
        let projectName = project.isEmpty || project == "/" ? "Antigravity" : project
        let id = UUID().uuidString.lowercased()

        if Self.agyQuestionTools.contains(tool) {
            let questions = Self.questions(args)
            if questions.isEmpty || questions.contains(where: { $0.options.isEmpty }) || waiting.count >= Self.maxWaiting {
                return reply(connection, Self.agyNone)
            }
            let view = ClaudeRequest(id: id, sessionId: convId, project: projectName, kind: .question(questions), app: .antigravity)
            var item = Waiting(view: view, connection: connection, timer: timer(id, Self.agyWait))
            item.none = Self.agyNone
            waiting.append(item)
            watch(connection, id)
            changed()
            return
        }

        if !Self.agyHeld.contains(tool) || waiting.count >= Self.maxWaiting { return reply(connection, Self.agyNone) }
        let text = Self.agyText(tool: tool, args: args)
        let view = ClaudeRequest(id: id, sessionId: convId, project: projectName,
                                 kind: .permission(tool: tool.isEmpty ? "Tool" : tool, text: text), app: .antigravity)
        var item = Waiting(view: view, connection: connection, timer: timer(id, Self.agyWait))
        item.none = Self.agyAsk
        waiting.append(item)
        watch(connection, id)
        changed()
    }

    /// A Codex event that only reports: live state for its row, its questions, and the end of a turn (spec 0052).
    private func codexEvent(_ body: [String: Any]) {
        let id = Self.text(body["session_id"], max: 100)
        guard !id.isEmpty else { return }
        let tool = Self.text(body["tool_name"], max: 80), input = body["tool_input"] as? [String: Any] ?? [:]
        switch Self.text(body["hook_event_name"], max: 40) {
        case "UserPromptSubmit", "PostToolUse":
            if Self.text(body["hook_event_name"], max: 40) == "UserPromptSubmit" {
                onTurnStarted(.codex, id)
            }
            codexWorking[id] = ""
            if tool == "request_user_input" { dropNotice { $0.toolUseId == Self.text(body["tool_use_id"], max: 100) } }
        case "PreToolUse":
            onTurnStarted(.codex, id)
            codexWorking[id] = ClaudeActivity.describe(tool: tool, input: input)
            let questions = Self.questions(input)
            if tool == "request_user_input", !questions.isEmpty, waiting.count + notices.count < Self.maxWaiting {
                let folder = URL(fileURLWithPath: Self.text(body["cwd"], max: 1000)).lastPathComponent
                let view = ClaudeRequest(id: UUID().uuidString.lowercased(), sessionId: id, project: folder.isEmpty || folder == "/" ? "Codex" : folder,
                                         kind: .question(questions), app: .codex)
                notices.append((view, Self.text(body["tool_use_id"], max: 100)))
                changed()
            }
        case "Stop", "Interrupt", "SessionEnd":
            // The turn is over, so nothing it asked can still be answered: hand held approvals back, drop its questions.
            codexWorking[id] = nil
            for item in waiting where item.view.app == .codex && item.view.sessionId == id { leave(item.view.id).map { reply($0.connection, $0.none) } }
            dropNotice { $0.view.sessionId == id }
            let transcript = Self.text(body["transcript_path"], max: 1000)
            let source = CodexSessions.source(transcript: transcript, home: codexFile.deletingLastPathComponent())
            if body["hook_event_name"] as? String == "Stop" {
                onUsageTurnEnd(.codex, transcript.isEmpty ? nil : transcript)
                if !isTerminalInFront(source) {
                    onCodexTurnEnd(id)
                    let turnId = Self.text(body["turn_id"], max: 100)
                    let parentId = Self.text(body["parent_session_id"] ?? body["parent_thread_id"], max: 100)
                    let task = Self.text(body["agent_type"], max: 120)
                    onCodexStop(
                        id,
                        transcript,
                        turnId.isEmpty ? nil : turnId,
                        parentId.isEmpty ? nil : parentId,
                        task.isEmpty ? nil : task,
                        Self.projectName(from: Self.text(body["cwd"], max: 1000))
                    )
                }
            }
        default: return
        }
        onCodexChange()
    }

    private func dropNotice(_ match: ((view: ClaudeRequest, toolUseId: String)) -> Bool) {
        let before = notices.count
        notices.removeAll(where: match)
        if notices.count != before { changed() }
    }

    private static func canonical(_ input: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// A tool finished, so whoever answered did it elsewhere (CLI, VS Code): drop the request it matches (spec 0039).
    private func dropAnswered(_ body: [String: Any]) {
        let session = Self.text(body["session_id"], max: 100), tool = Self.text(body["tool_name"], max: 80)
        let useId = Self.text(body["tool_use_id"], max: 100), input = Self.canonical(body["tool_input"] as? [String: Any] ?? [:])
        for item in waiting where item.view.sessionId == session {
            let same = item.toolUseId.isEmpty ? (item.tool == tool && item.input == input) : item.toolUseId == useId
            if same { leave(item.view.id).map { reply($0.connection, $0.none) } }
        }
    }

    /// The queue changed: the sessions with a request waiting show as such, and the Notch is told.
    private func changed() {
        sessions.waiting = Set(waiting.map(\.view.sessionId))
        onChange(requests)
    }

    /// The 60 s fall through: an empty reply, so Claude shows its own prompt.
    private func timer(_ id: String, _ seconds: TimeInterval? = nil) -> Task<Void, Never> {
        Task { @MainActor [weak self, fallThrough] in
            try? await Task.sleep(for: .seconds(seconds ?? fallThrough))
            guard !Task.isCancelled, let self else { return }
            leave(id).map { reply($0.connection, $0.none) }
        }
    }

    /// Claude gave up on this request (moved on, the session ended): drop it.
    private func watch(_ connection: NWConnection, _ id: String) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] _, _, complete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if complete || error != nil { self.leave(id) } else { self.watch(connection, id) }
            }
        }
    }

    /// Takes a request out of the queue, whatever the reason.
    @discardableResult
    private func leave(_ id: String) -> Waiting? {
        guard let i = waiting.firstIndex(where: { $0.view.id == id }) else { return nil }
        let item = waiting.remove(at: i)
        item.timer?.cancel()
        changed()
        return item
    }

    /// Typing an answer, or the pointer on the request, pauses the 60 s timer; letting go of all displays' holds restarts it.
    public func hold(_ id: String, _ on: Bool, _ why: Hold = .typing, displayID: UInt32 = 0) {
        let key = HoldKey(kind: why, displayID: displayID)
        guard let i = waiting.firstIndex(where: { $0.view.id == id }), waiting[i].held.contains(key) != on else { return }
        if on { waiting[i].held.insert(key) } else { waiting[i].held.remove(key) }
        waiting[i].timer?.cancel()
        // ponytail: Antigravity's 30 s restarts on letting go, so a long hover can outlast its 35 s hook timeout; it then shows its own prompt.
        waiting[i].timer = waiting[i].held.isEmpty ? timer(id, waiting[i].view.app == .antigravity ? Self.agyWait : nil) : nil
    }

    /// Ref-counted hold overload with `(id, kind, on, displayID:)` parameter order.
    public func hold(_ id: String, _ kind: Hold, _ on: Bool, displayID: UInt32 = 0) {
        hold(id, on, kind, displayID: displayID)
    }

    /// Clears all holds associated with `displayID` (e.g., when a display disconnects) and restarts timers if empty.
    public func clearHolds(displayID: UInt32) {
        for i in waiting.indices {
            let before = waiting[i].held.count
            waiting[i].held = waiting[i].held.filter { $0.displayID != displayID }
            if waiting[i].held.count != before, waiting[i].held.isEmpty {
                waiting[i].timer?.cancel()
                let id = waiting[i].view.id
                waiting[i].timer = timer(id, waiting[i].view.app == .antigravity ? Self.agyWait : nil)
            }
        }
    }

    /// The click. False (and the request stays) for a choice a request of that kind cannot be answered with.
    @discardableResult
    public func answer(_ id: String, _ choice: ClaudeChoice) -> Bool {
        if notices.contains(where: { $0.view.id == id }) {
            guard choice == .pass else { return false } // answered in Codex only
            dropNotice { $0.view.id == id }
            return true
        }
        guard let item = waiting.first(where: { $0.view.id == id }) else { return false }
        if choice == .pass {
            leave(id); reply(item.connection, item.none)
            return true
        }
        if item.view.app == .antigravity {
            switch item.view.kind {
            case .permission:
                // Approve once for this call only; a deny rule the user set in Antigravity still wins.
                let decision: [String: Any]
                switch choice {
                case .allow: decision = ["decision": "auto_approve", "reason": "Approved from CatNotch"]
                case .deny: decision = ["decision": "deny", "reason": "Declined from CatNotch"]
                default: return false
                }
                leave(id)
                reply(item.connection, decision)
                return true
            case .question(let questions):
                guard case .answers(let given) = choice, let chosen = Self.validatedAnswers(given, for: questions) else { return false }
                let summary = questions.map { "\($0.question): \(chosen[$0.question] ?? "")" }.joined(separator: "\n")
                leave(id)
                reply(item.connection, ["decision": "deny", "reason": "User answered in CatNotch:\n\(summary)"])
                return true
            }
        }
        switch item.view.kind {
        case .permission:
            let decision: [String: Any]
            switch choice {
            case .allow: decision = ["behavior": "allow"]
            // Codex fails closed on `interrupt`, so only Claude gets it.
            case .deny: decision = item.view.app == .codex ? ["behavior": "deny", "message": "Denied from CatNotch"] : ["behavior": "deny", "message": "Denied from CatNotch", "interrupt": false]
            case .always:
                guard !item.suggestions.isEmpty else { return false }
                decision = ["behavior": "allow", "updatedPermissions": item.suggestions]
            default: return false
            }
            leave(id)
            reply(item.connection, ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]])
        case .question(let questions):
            guard case .answers(let given) = choice, let chosen = Self.validatedAnswers(given, for: questions) else { return false }
            // Claude needs its own question list back with the answers added.
            let list = questions.map { q -> [String: Any] in
                ["question": q.question, "header": q.header, "multiSelect": q.multiSelect, "options": q.options.map { ["label": $0.label, "description": $0.description] }]
            }
            leave(id)
            reply(item.connection, ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": ["questions": list, "answers": chosen]]])
        }
        return true
    }

    // MARK: Lifecycle

    /// At launch: starts the server for a saved "on" (Claude, Antigravity or both), and points the hook entries at the live port.
    /// Always re-synced: a file can hold an older port (another instance moved it), and the hooks then fail silently.
    public func start() async {
        guard setting.enabled || setting.antigravity || setting.codex, !isRunning else { return }
        guard await run() else {
            claudeLogger.error("No free port for the Claude hook server")
            setProblem("No free port for the hook server.")
            return
        }
        guard !Task.isCancelled, setting.enabled || setting.antigravity || setting.codex else {
            stop()
            return
        }
        do {
            if setting.enabled { try ClaudeSettingsFile.edit(settingsFile, add: true, port: port, token: setting.token) }
            if setting.antigravity { try AntigravityHooksFile.edit(antigravityFile, add: true, port: port, token: setting.token) }
            // ponytail: any change to our entries counts, a reorder by another app too; Codex then asks for trust it may not need.
            if setting.codex, try CodexHooksFile.edit(codexFile, script: codexScript, add: true, port: port, token: setting.token) { codexNeedsTrust = true }
            setProblem(nil)
        } catch {
            claudeLogger.error("Could not sync hooks to the server port (code: \((error as NSError).code, privacy: .public))")
            setProblem("Could not sync hooks to the server port.")
        }
    }

    /// Starts the server and writes the hook entries; `.invalid` leaves a settings file that is not JSON alone.
    public func enable() async -> Enabled {
        await turnOn(\.enabled) {
            try ClaudeSettingsFile.edit(self.settingsFile, add: true, port: self.port, token: self.setting.token)
            self.startScanning()
        }
    }

    /// Removes our entries and stops (unless Antigravity still needs the server). A file that is not JSON holds none of ours to remove.
    @discardableResult
    public func disable() -> Bool {
        var ok = true
        do { try ClaudeSettingsFile.edit(settingsFile, add: false, port: port, token: setting.token) } catch ClaudeSettingsFile.Failure.invalid {} catch { ok = false }
        turnOff(\.enabled)
        scanning?.cancel(); scanning = nil
        sessions.clear()
        return ok
    }

    /// Antigravity approvals (spec 0048): the server, and our entry in its `hooks.json`.
    public func enableAntigravity() async -> Enabled {
        await turnOn(\.antigravity) { try AntigravityHooksFile.edit(self.antigravityFile, add: true, port: self.port, token: self.setting.token) }
    }

    @discardableResult
    public func disableAntigravity() -> Bool {
        var ok = true
        do { try AntigravityHooksFile.edit(antigravityFile, add: false, port: port, token: setting.token) } catch ClaudeSettingsFile.Failure.invalid {} catch { ok = false }
        for item in waiting where item.view.app == .antigravity { leave(item.view.id).map { reply($0.connection, $0.none) } }
        antigravityActivity = [:]
        onAntigravityChange()
        turnOff(\.antigravity)
        return ok
    }

    /// Codex on the Notch: the server, our entries in its `hooks.json`, and the script they run.
    public func enableCodex() async -> Enabled {
        await turnOn(\.codex) { try CodexHooksFile.edit(self.codexFile, script: self.codexScript, add: true, port: self.port, token: self.setting.token) }
    }

    @discardableResult
    public func disableCodex() -> Bool {
        var ok = true
        do { try CodexHooksFile.edit(codexFile, script: codexScript, add: false, port: port, token: setting.token) } catch ClaudeSettingsFile.Failure.invalid {} catch { ok = false }
        for item in waiting where item.view.app == .codex { leave(item.view.id).map { reply($0.connection, $0.none) } }
        dropNotice { _ in true }
        codexWorking = [:]
        codexNeedsTrust = false
        onCodexChange()
        turnOff(\.codex)
        return ok
    }

    private func turnOn(_ flag: WritableKeyPath<ClaudeHooksSetting, Bool>, write: () throws -> Void) async -> Enabled {
        // Field by field, so the saved sound survives.
        store.update {
            $0.claudeHooks[keyPath: flag] = true
            if $0.claudeHooks.token.isEmpty { $0.claudeHooks.token = Self.newToken() }
        }
        let running = if isRunning { true } else { await run() }
        guard running else {
            store.update { $0.claudeHooks[keyPath: flag] = false }
            return .port
        }
        do {
            try write()
        } catch ClaudeSettingsFile.Failure.invalid {
            return .invalid // the server keeps running, so a snippet pasted in by hand still works
        } catch {
            turnOff(flag)
            return .write
        }
        listenerFailures = 0
        setProblem(nil)
        return .ok
    }

    /// Clears the flag, and stops the server once nothing needs it.
    private func turnOff(_ flag: WritableKeyPath<ClaudeHooksSetting, Bool>) {
        if setting[keyPath: flag] { store.update { $0.claudeHooks[keyPath: flag] = false } }
        if !setting.enabled && !setting.antigravity && !setting.codex { stop() }
    }

    private func run() async -> Bool {
        let got = await listen(from: setting.port)
        guard got != 0 else { return false }
        port = got
        if setting.enabled { startScanning() }
        if got != setting.port { store.update { $0.claudeHooks.port = got } }
        return true
    }

    private static func newToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}
