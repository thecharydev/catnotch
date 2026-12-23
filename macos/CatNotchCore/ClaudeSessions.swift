import Foundation
import SQLite3

/// One Claude Code session, as the Claude page lists it (spec 0033).
public struct ClaudeSession: Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable { case working, compacting, idle, waiting, done }
    public var id: String
    public var project: String
    public var source: ClaudeSource
    public var state: State
    /// The last activity: a hook event or a write to the transcript, whichever is later.
    public var at: Date
    /// What you last typed, on one line, 120 characters at most.
    public var last: String
    /// What names it: Claude's latest title for it, else the start of your first message, else the folder (spec 0042).
    public var title: String = ""
    /// The tool it is running right now, as "Bash: swift test". Empty unless it is working.
    public var activity: String = ""
}

/// What Claude writes to a session's transcript (`<config dir>/projects/<folder>/<id>.jsonl`, one JSON object a line).
enum ClaudeTranscript {
    /// The whole lines in the last `bytes` of the file, parsed. A first line cut in half is dropped.
    static func tail(_ path: String, bytes: Int) -> [[String: Any]] {
        guard let handle = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    /// The text blocks of a user or assistant entry (a plain string counts as one).
    static func texts(_ entry: [String: Any]) -> [String] {
        let content = (entry["message"] as? [String: Any])?["content"]
        if let text = content as? String { return [text] }
        return (content as? [[String: Any]] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
    }

    static let interrupt = "[Request interrupted by user"

    /// Esc sends no Stop hook, but Claude writes "[Request interrupted by user…]" as a user message. Other entries
    /// (snapshots, costs) come after it, so only user and assistant entries count; and a marker older than `since` is
    /// from an earlier turn.
    static func interrupted(_ path: String, since: Date) -> Bool {
        let last = tail(path, bytes: 4096).last { ($0["type"] as? String == "user" || $0["type"] as? String == "assistant") && $0["isSidechain"] as? Bool != true }
        guard let last, last["type"] as? String == "user", texts(last).first?.hasPrefix(interrupt) == true,
              let stamp = last["timestamp"] as? String else { return false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return (formatter.date(from: stamp) ?? .distantPast) >= since
    }

    /// What you typed in a user entry, one string a text block. Sidechains, slash command echoes and the interrupt marker are not.
    private static func typed(_ entry: [String: Any]) -> [String] {
        guard entry["type"] as? String == "user", entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true else { return [] }
        return texts(entry).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !($0.isEmpty || $0.hasPrefix("<command-") || $0.hasPrefix("<local-command") || $0.hasPrefix("Caveat:") || $0.hasPrefix(interrupt))
        }
    }

    private static func oneLine(_ text: String, limit: Int) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit)) }

    /// The last thing you typed, on one line.
    static func lastSaid(_ path: String, limit: Int = 120) -> String {
        oneLine(tail(path, bytes: 256 * 1024).flatMap(typed).last ?? "", limit: limit)
    }

    /// The first thing you typed, from the head of the file: the name of a session Claude has not titled yet.
    static func firstSaid(_ path: String, limit: Int = 50) -> String {
        guard let handle = FileHandle(forReadingAtPath: path), let data = try? handle.read(upToCount: 65536) else { return "" }
        try? handle.close()
        let lines = data.split(separator: UInt8(ascii: "\n")) // a line cut at 64KB just fails to parse
        let entries = lines.compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        return oneLine(entries.flatMap(typed).first ?? "", limit: limit)
    }

    /// Claude's own title for the session: the newest `ai-title` entry (they repeat through the file as it is retitled).
    static func aiTitle(_ path: String) -> String {
        let title = tail(path, bytes: 256 * 1024).last { $0["type"] as? String == "ai-title" }?["aiTitle"] as? String
        return oneLine(title ?? "", limit: 100)
    }
}

/// The tool a session is running, as one short line for its row (spec 0042).
public enum ClaudeActivity {
    public static func describe(tool: String, input: [String: Any]) -> String {
        func field(_ key: String) -> String? { (input[key] as? String).map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") } }
        let detail: String?
        switch tool {
        case "Bash": detail = field("command")
        case "Read", "Edit", "Write", "MultiEdit": detail = field("file_path").map { URL(fileURLWithPath: $0).lastPathComponent }
        case "NotebookEdit": detail = field("notebook_path").map { URL(fileURLWithPath: $0).lastPathComponent }
        case "Grep", "Glob": detail = field("pattern")
        case "WebFetch": detail = field("url")
        case "WebSearch": detail = field("query")
        case "Task", "Agent": detail = field("description")
        default: detail = nil
        }
        // An MCP tool is "mcp__server__name": the name is what says what it does.
        let name = tool.hasPrefix("mcp__") ? String(tool.components(separatedBy: "__").last ?? tool) : tool
        return String((detail.map { "\(name): \($0)" } ?? name).prefix(100))
    }
}

/// Every live Claude session and what it is doing, from the hook events and Claude's own files. Use from the main actor.
@MainActor
public final class ClaudeSessions {
    private final class Entry {
        enum Phase { case working, compacting, idle }
        let id: String
        var cwd = ""
        var source = ClaudeSource.unknown
        var phase = Phase.idle
        var at = Date.distantPast
        var transcript = ""
        var mtime = Date.distantPast
        var sourceRead = false
        /// The transcript time the interrupt check last looked at, and the last message was last read at.
        var checked = Date.distantPast
        var tailed = Date.distantPast
        var last = ""
        var aiTitle = ""
        var firstSaid = ""
        var activity = ""
        var pid = 0
        init(id: String) { self.id = id }
    }

    private let configDir: URL
    private let clock: () -> Date
    private let alive: (Int) -> Bool
    private let staleAfter: TimeInterval
    private var entries: [String: Entry] = [:]
    private var lastSent: [ClaudeSession] = []

    private static let maxSessions = 20

    /// Called with the list whenever it really changed.
    public var onChange: ([ClaudeSession]) -> Void = { _ in }
    /// The sessions with a request waiting on a click: they show as `waiting`, and are not judged interrupted.
    public var waiting: Set<String> = [] { didSet { if waiting != oldValue { emit() } } }

    /// Sessions that finished a turn and have not been looked at since: they show as `done` instead of `idle`.
    public private(set) var done: Set<String> = []
    /// The user looked at the list: "Done" goes back to idle.
    public func markSeen() { if !done.isEmpty { done = []; emit() } }

    public init(configDir: URL, now: @escaping () -> Date = Date.init, alive: @escaping (Int) -> Bool = ClaudeSessions.isAlive, staleAfter: TimeInterval = 600) {
        self.configDir = configDir
        clock = now
        self.alive = alive
        self.staleAfter = staleAfter
    }

    /// A process that exists, even if it is not ours to signal.
    public nonisolated static func isAlive(_ pid: Int) -> Bool {
        guard pid > 0, let id = pid_t(exactly: pid) else { return false }
        return kill(id, 0) == 0 || errno == EPERM
    }

    private static func text(_ value: Any?, max: Int) -> String { (value as? String).map { String($0.prefix(max)) } ?? "" }

    public var list: [ClaudeSession] {
        entries.values
            .map { e in
                let project = e.cwd.isEmpty ? "" : URL(fileURLWithPath: e.cwd).lastPathComponent
                let state: ClaudeSession.State = waiting.contains(e.id) ? .waiting : e.phase == .working ? .working : e.phase == .compacting ? .compacting : done.contains(e.id) ? .done : .idle
                return ClaudeSession(id: e.id, project: project.isEmpty || project == "/" ? "Claude" : project, source: e.source, state: state, at: max(e.at, e.mtime), last: e.last,
                                     title: !e.aiTitle.isEmpty ? e.aiTitle : !e.firstSaid.isEmpty ? e.firstSaid : project.isEmpty || project == "/" ? "Claude" : project,
                                     activity: e.phase == .working && !waiting.contains(e.id) ? e.activity : "")
            }
            .sorted { $0.at > $1.at }
            .prefix(Self.maxSessions).map { $0 }
    }

    /// The process of a session, for finding its window.
    public func pid(of id: String) -> Int? { entries[id].flatMap { $0.pid > 0 ? $0.pid : nil } }

    public func clear() {
        entries = [:]
        emit()
    }

    private func emit() {
        let next = list
        guard next != lastSent else { return }
        lastSent = next
        onChange(next)
    }

    /// A hook event (or a request) for a session: note it, and what it says about the state.
    /// True when it ended a turn that was working: the moment for the sound.
    @discardableResult
    public func seen(_ body: [String: Any]) -> Bool {
        let id = Self.text(body["session_id"], max: 100)
        guard !id.isEmpty else { return false }
        let event = Self.text(body["hook_event_name"], max: 40)
        if event == "SessionEnd" {
            entries[id] = nil
            done.remove(id)
            emit()
            return false
        }
        let now = clock()
        let entry = entries[id] ?? Entry(id: id)
        let cwd = Self.text(body["cwd"], max: 1000)
        if !cwd.isEmpty { entry.cwd = cwd }
        let transcript = Self.text(body["transcript_path"], max: 1000)
        if !transcript.isEmpty { entry.transcript = transcript }
        let was = entry.phase
        // A manual /compact is a turn of its own and, as far as the docs say, ends with PostCompact and no Stop: idle then.
        // An auto compact happens mid turn, so the turn goes on.
        let ends = event == "Stop" || (event == "PostCompact" && body["trigger"] as? String == "manual")
        if !ends { done.remove(id) }
        entry.phase = ends ? .idle : event == "PreCompact" ? .compacting : .working
        entry.at = now
        entry.activity = event == "PreToolUse" ? ClaudeActivity.describe(tool: Self.text(body["tool_name"], max: 80), input: body["tool_input"] as? [String: Any] ?? [:]) : ""
        entries[id] = entry
        readSource(entry)
        if entry.firstSaid.isEmpty, !entry.transcript.isEmpty { entry.firstSaid = ClaudeTranscript.firstSaid(entry.transcript) }
        let finished = event == "Stop" && was == .working
        if finished { done.insert(id) }
        emit()
        return finished
    }

    /// CLI or VS Code, from the first lines of the transcript. Read once per session.
    private func readSource(_ entry: Entry) {
        guard !entry.sourceRead, !entry.transcript.isEmpty, let handle = FileHandle(forReadingAtPath: entry.transcript) else { return }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 65536)) ?? Data(), as: UTF8.self)
        guard let key = head.range(of: "\"entrypoint\":\"") else { return }
        switch head[key.upperBound...].prefix(while: { $0 != "\"" }) {
        case "cli": entry.source = .cli
        case "claude-vscode": entry.source = .vscode
        default: entry.source = .unknown
        }
        entry.sourceRead = true
    }

    /// Claude keeps one file per running session in `<config dir>/sessions` (its pid, id and folder). That is the
    /// list of live sessions. Called every few seconds.
    public func scan() {
        let now = clock()
        var live: Set<String> = []
        let dir = configDir.appendingPathComponent("sessions")
        for file in ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []) where file.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(file)),
                  let info = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            let id = Self.text(info["sessionId"], max: 100)
            guard !id.isEmpty, let pid = (info["pid"] as? NSNumber)?.intValue, alive(pid) else { continue }
            live.insert(id)
            let entry = entries[id] ?? Entry(id: id)
            let cwd = Self.text(info["cwd"], max: 1000)
            if !cwd.isEmpty { entry.cwd = cwd }
            entry.pid = pid
            // The transcript lives in a folder named after the cwd (letters and digits kept, the rest a dash).
            if entry.transcript.isEmpty {
                let folder = String(entry.cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
                entry.transcript = configDir.appendingPathComponent("projects/\(folder)/\(id).jsonl").path
            }
            if let modified = (try? FileManager.default.attributesOfItem(atPath: entry.transcript))?[.modificationDate] as? Date { entry.mtime = modified }
            entries[id] = entry
        }
        for (id, entry) in entries {
            if !live.contains(id) {
                entries[id] = nil
            } else if entry.phase != .idle && now.timeIntervalSince(max(entry.at, entry.mtime)) > staleAfter {
                entry.phase = .idle // the last resort: Claude said nothing for a long time
            } else {
                readSource(entry)
                if entry.mtime != entry.tailed {
                    entry.tailed = entry.mtime
                    entry.last = ClaudeTranscript.lastSaid(entry.transcript)
                    entry.aiTitle = ClaudeTranscript.aiTitle(entry.transcript)
                    if entry.firstSaid.isEmpty { entry.firstSaid = ClaudeTranscript.firstSaid(entry.transcript) }
                }
                // Only when the transcript changed, and not while Claude waits on a request: a quiet transcript means
                // nothing (long builds write nothing for minutes).
                if entry.phase == .working, !waiting.contains(id), entry.mtime != entry.checked {
                    entry.checked = entry.mtime
                    if ClaudeTranscript.interrupted(entry.transcript, since: entry.at) { entry.phase = .idle }
                }
            }
        }
        emit()
    }
}

/// Sessions hidden from the page until they have news (spec 0033 AC-5): session id to the time it was archived.
public enum ClaudeArchive {
    /// A session stays hidden while it was archived at or after its last activity.
    public static func visible(_ sessions: [ClaudeSession], archived: [String: Double]) -> [ClaudeSession] {
        sessions.filter { session in
            guard let at = archived[session.id] else { return true }
            return at < session.at.timeIntervalSince1970
        }
    }

    /// `archived` with `id` added now, and what is over a month old gone, so the list cannot grow for ever.
    public static func archiving(_ id: String, in archived: [String: Double], now: Date) -> [String: Double] {
        var next = archived.filter { now.timeIntervalSince1970 - $0.value < 30 * 86_400 }
        next[id] = now.timeIntervalSince1970
        return next
    }
}

extension StoreData {
    public var claudeArchived: [String: Double] {
        get {
            guard case .object(let o)? = settings["claudeArchived"] else { return [:] }
            return o.compactMapValues { if case .number(let n) = $0 { n } else { nil } }
        }
        set { settings["claudeArchived"] = .object(newValue.mapValues { .number($0) }) }
    }
}

/// Which app owns a session (spec 0033 AC-6).
public enum ClaudeFocus {
    /// From `pid`, up the parents to the first process inside an `.app` bundle, and that bundle's path. `ps` is the output
    /// of `ps -axo pid=,ppid=,comm=`. Nil when there is none (a terminal that is not an app).
    public static func appPath(pid: Int, ps: String) -> String? {
        var table: [Int: (parent: Int, command: String)] = [:]
        for line in ps.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let id = Int(parts[0]), let parent = Int(parts[1]) else { continue }
            table[id] = (parent, parts[2].trimmingCharacters(in: .whitespaces))
        }
        var at = pid
        for _ in 0..<50 {
            guard at > 1, let process = table[at] else { return nil }
            if let bundle = process.command.range(of: ".app/") { return String(process.command[..<bundle.upperBound].dropLast()) }
            at = process.parent
        }
        return nil
    }
}

/// Antigravity conversations for the AI sessions page, read from its own `conversation_summaries.db`. No hooks needed.
public enum AntigravitySessions {
    public static var standardDB: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
    }

    /// Running conversations, and ones touched in the last `recent` seconds. Subagents and killed ones are left out.
    public static func read(_ db: URL = standardDB, now: Date = Date(), recent: TimeInterval = 3600) -> [ClaudeSession] {
        let sql = """
            SELECT conversation_id, title, preview, workspace_uris, status, strftime('%s', last_modified_time) FROM conversation_summaries
            WHERE killed = 0 AND nesting_depth = 0
              AND (status = 'CASCADE_RUN_STATUS_RUNNING' OR not_fully_idle != 0 OR strftime('%s', last_modified_time) >= ?)
            ORDER BY last_modified_time DESC LIMIT 20
            """
        return (ReadOnlyDB.rows(db, sql, bind: String(Int(now.timeIntervalSince1970 - recent))) ?? []).map { row in
            let uris = (try? JSONSerialization.jsonObject(with: Data(row[3].utf8))) as? [String] ?? []
            let project = uris.first.flatMap { URL(string: $0)?.lastPathComponent } ?? "Antigravity"
            let title = row[1].isEmpty ? String(row[2].prefix(50)) : row[1]
            return ClaudeSession(id: row[0], project: project, source: .antigravity, state: row[4] == "CASCADE_RUN_STATUS_RUNNING" ? .working : .idle,
                                 at: Date(timeIntervalSince1970: Double(row[5]) ?? 0), last: "", title: title.isEmpty ? project : title)
        }
    }

    /// The turns that ended between two polls: seen running and now idle, or idle both times but touched since (a turn
    /// shorter than the poll). Only sessions the last poll knew, so launch announces nothing.
    public static func finished(old: [ClaudeSession], new: [ClaudeSession]) -> [ClaudeSession] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return new.filter { now in
            guard now.state == .idle, let was = before[now.id] else { return false }
            return was.state == .working || now.at > was.at
        }
    }

    public struct Metadata: Equatable, Sendable {
        public var title: String
        public var project: String
        public var parentConversationId: String?
        public var nestingDepth: Int
        /// Ordered from immediate parent up to root ancestor.
        public var ancestors: [AgentAncestorLink] = []
    }

    /// Reads hierarchy and display metadata for a conversation (including sub-agents) from `conversation_summaries.db`.
    public static func metadata(for conversationId: String, db: URL = standardDB) -> Metadata? {
        guard !conversationId.isEmpty else { return nil }
        let sql = """
            SELECT title, preview, workspace_uris, parent_conversation_id, nesting_depth
            FROM conversation_summaries WHERE conversation_id = ? LIMIT 1
            """
        guard let row = ReadOnlyDB.rows(db, sql, bind: conversationId)?.first else { return nil }
        let uris = (try? JSONSerialization.jsonObject(with: Data(row[2].utf8))) as? [String] ?? []
        let project = uris.first.flatMap { URL(string: $0)?.lastPathComponent } ?? "Antigravity"
        let rawTitle = row[0].isEmpty ? String(row[1].prefix(50)) : row[0]
        let title = rawTitle.isEmpty ? project : rawTitle
        let parent = row[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let depth = Int(row[4]) ?? 0

        let parentSql = "SELECT parent_conversation_id FROM conversation_summaries WHERE conversation_id = ? LIMIT 1"
        let ancestors = collectAncestors(startingAt: conversationId, firstParent: parent) { id in
            ReadOnlyDB.rows(db, parentSql, bind: id)?.first?[0].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return Metadata(
            title: title,
            project: project,
            parentConversationId: parent.isEmpty ? nil : parent,
            nestingDepth: depth,
            ancestors: ancestors
        )
    }
}

public struct AgentAncestorLink: Equatable, Sendable {
    public var childId: String
    public var parentId: String

    public init(childId: String, parentId: String) {
        self.childId = childId
        self.parentId = parentId
    }
}

private func collectAncestors(
    startingAt id: String,
    firstParent: String,
    nextParent: (String) -> String?
) -> [AgentAncestorLink] {
    var ancestors: [AgentAncestorLink] = []
    var currentChild = id
    var currentParent = firstParent
    var visited: Set<String> = [id]
    for _ in 0..<32 {
        guard !currentParent.isEmpty, visited.insert(currentParent).inserted else { break }
        ancestors.append(AgentAncestorLink(childId: currentChild, parentId: currentParent))
        guard let next = nextParent(currentParent) else { break }
        currentChild = currentParent
        currentParent = next
    }
    return ancestors
}

/// Another app's SQLite database, opened read only.
enum ReadOnlyDB {
    /// Every row of `sql` as text columns, nil when the file cannot be read.
    static func rows(_ db: URL, _ sql: String, bind: String? = nil) -> [[String]]? {
        // Read live WAL data when `-wal`/`-shm` exist; when the app checkpoints them away, a WAL-mode DB cannot
        // open plain `SQLITE_OPEN_READONLY` because SQLite cannot create `-shm`, so fall back to `?immutable=1`.
        query(db.path, flags: SQLITE_OPEN_READONLY, sql, bind)
            ?? query(URL(fileURLWithPath: db.path).absoluteString + "?immutable=1", flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, sql, bind)
    }

    private static func query(_ target: String, flags: Int32, _ sql: String, _ bind: String?) -> [[String]]? {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(target, &handle, flags, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(handle) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        if let bind { sqlite3_bind_text(statement, 1, bind, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
        let columns = sqlite3_column_count(statement)
        var rows: [[String]] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append((0..<columns).map { i in sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" })
            case SQLITE_DONE: return rows
            default: return nil
            }
        }
    }
}

/// Codex conversations for the AI sessions page (spec 0052), read from its own `state_5.sqlite`. Running or idle comes
/// from its hooks, so every row here is idle.
public enum CodexSessions {
    /// `$CODEX_HOME`, else `~/.codex`.
    public static var home: URL {
        if let dir = ProcessInfo.processInfo.environment["CODEX_HOME"], !dir.isEmpty { return URL(fileURLWithPath: dir) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    }

    /// Conversations touched in the last `recent` seconds, and `keep` (the ones its hooks say are running) whatever their
    /// age. Archived ones, subagents (`source` is JSON) and `codex exec` runs are left out.
    public static func read(_ db: URL = home.appendingPathComponent("state_5.sqlite"), now: Date = Date(), recent: TimeInterval = 3600, keep: Set<String> = []) -> [ClaudeSession] {
        let sql = """
            SELECT id, name, title, first_user_message, cwd, source, originator, updated_at_ms FROM threads
            WHERE archived = 0 AND source NOT LIKE '{%' AND source != 'exec'
            ORDER BY updated_at_ms DESC LIMIT 50
            """
        let cutoff = (now.timeIntervalSince1970 - recent) * 1000
        return (ReadOnlyDB.rows(db, sql) ?? []).compactMap { row in
            let at = Double(row[7]) ?? 0
            guard at >= cutoff || keep.contains(row[0]) else { return nil }
            let folder = URL(fileURLWithPath: row[4]).lastPathComponent
            let project = folder.isEmpty || folder == "/" ? "Codex" : folder
            let said = String(row[3].split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(50))
            let title = [row[1], row[2], said].first { !$0.isEmpty } ?? project
            return ClaudeSession(id: row[0], project: project, source: row[5] == "cli" ? .codexCLI : .codex, state: .idle,
                                 at: Date(timeIntervalSince1970: at / 1000), last: "", title: title)
        }
        .prefix(20).map { $0 }
    }

    /// CLI or desktop, from the `session_meta` line at the head of a conversation file. Only files under `home/sessions`.
    public static func source(transcript path: String, home: URL = home) -> ClaudeSource {
        let sessions = home.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard !path.isEmpty, file.path.hasPrefix(sessions), let handle = try? FileHandle(forReadingFrom: file) else { return .unknown }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 65536)) ?? Data(), as: UTF8.self)
        guard let key = head.range(of: "\"source\":\"") else { return .unknown }
        return head[key.upperBound...].prefix(while: { $0 != "\"" }) == "cli" ? .codexCLI : .codex
    }

    public struct Metadata: Equatable, Sendable {
        public var title: String?
        public var project: String?
        public var source: ClaudeSource
        public var parentThreadId: String?
        public var isSubagent: Bool
        public var ancestors: [AgentAncestorLink] = []
    }

    /// Reads hierarchy and display metadata for a Codex thread (including sub-agent threads) from `state_5.sqlite` or its transcript.
    public static func metadata(
        for threadId: String,
        transcript: String = "",
        db: URL = home.appendingPathComponent("state_5.sqlite"),
        home: URL = home
    ) -> Metadata? {
        guard !threadId.isEmpty else { return nil }
        let sql = """
            SELECT title, name, first_user_message, cwd, source, agent_nickname, agent_role, attached_thread_parent_id, originator
            FROM threads WHERE id = ? LIMIT 1
            """
        if let row = ReadOnlyDB.rows(db, sql, bind: threadId)?.first {
            let folder = URL(fileURLWithPath: row[3]).lastPathComponent
            let project = (folder.isEmpty || folder == "/") ? nil : folder
            let said = String(row[2].split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(50))
            let nickname = row[5].trimmingCharacters(in: .whitespacesAndNewlines)
            let role = row[6].trimmingCharacters(in: .whitespacesAndNewlines)
            let parsedSource = parseSubagentSource(row[4])
            let attachedParent = row[7].trimmingCharacters(in: .whitespacesAndNewlines)
            let parentId = parsedSource.parentThreadId ?? (attachedParent.isEmpty ? nil : attachedParent)
            let isSubagent = parsedSource.isSubagent || parentId != nil
            let taskTitle = [nickname, role, row[1], row[0], said]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            let resolvedSource: ClaudeSource = (row[4] == "cli" || row[8] == "codex_cli_rs") ? .codexCLI : .codex

            let parentSql = "SELECT source, attached_thread_parent_id FROM threads WHERE id = ? LIMIT 1"
            let ancestors = collectAncestors(startingAt: threadId, firstParent: parentId ?? "") { id in
                guard let nextRow = ReadOnlyDB.rows(db, parentSql, bind: id)?.first else { return nil }
                let nextParsed = parseSubagentSource(nextRow[0])
                let nextAttached = nextRow[1].trimmingCharacters(in: .whitespacesAndNewlines)
                return nextParsed.parentThreadId ?? nextAttached
            }

            return Metadata(
                title: taskTitle,
                project: project,
                source: resolvedSource,
                parentThreadId: parentId,
                isSubagent: isSubagent,
                ancestors: ancestors
            )
        }

        // Fallback: inspect session_meta line in transcript if DB row is not yet flushed.
        if let meta = transcriptMeta(transcript: transcript, home: home) {
            return meta
        }
        return nil
    }

    private static func parseSubagentSource(_ raw: String) -> (isSubagent: Bool, parentThreadId: String?, nickname: String?, role: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let subagent = obj["subagent"] else {
            return (false, nil, nil, nil)
        }
        if let dict = subagent as? [String: Any],
           let spawn = dict["thread_spawn"] as? [String: Any] {
            let parent = (spawn["parent_thread_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let nickname = (spawn["agent_nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let role = (spawn["agent_role"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (true, parent?.isEmpty == false ? parent : nil, nickname, role)
        }
        return (true, nil, nil, nil)
    }

    private static func transcriptMeta(transcript path: String, home: URL) -> Metadata? {
        let sessions = home.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard !path.isEmpty, file.path.hasPrefix(sessions), let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 65536)) ?? Data(), as: UTF8.self)
        guard let firstLine = head.split(separator: "\n", maxSplits: 1).first,
              let data = String(firstLine).data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = obj["payload"] as? [String: Any] else { return nil }

        let cwd = payload["cwd"] as? String ?? ""
        let folder = URL(fileURLWithPath: cwd).lastPathComponent
        let project = (folder.isEmpty || folder == "/") ? nil : folder

        if let sourceStr = payload["source"] as? String {
            return Metadata(title: nil, project: project, source: sourceStr == "cli" ? .codexCLI : .codex, parentThreadId: nil, isSubagent: false)
        }
        if let sourceObj = payload["source"] as? [String: Any],
           let subagent = sourceObj["subagent"] {
            var parentId: String?
            var task: String?
            if let dict = subagent as? [String: Any], let spawn = dict["thread_spawn"] as? [String: Any] {
                parentId = (spawn["parent_thread_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                task = (spawn["agent_nickname"] as? String) ?? (spawn["agent_role"] as? String)
            }
            let originator = payload["originator"] as? String
            return Metadata(title: task, project: project, source: originator == "codex_cli_rs" ? .codexCLI : .codex, parentThreadId: parentId, isSubagent: true)
        }
        return nil
    }
}
