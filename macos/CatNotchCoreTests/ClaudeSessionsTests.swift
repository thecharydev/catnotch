import Darwin
import Foundation
import Testing
@testable import CatNotchCore

// Spec 0033: the sessions, driven by hook events and Claude's own files in a temp config folder, never the real ~/.claude.
// Ported from the "interrupted sessions" tests in main/ipc/claude.test.ts.

private final class Clock: @unchecked Sendable {
    var now = Date()
    var alive = true
}

/// One test's world: a live session ("sess", in /work/proj) with a transcript.
@MainActor private final class World {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let clock = Clock()
    let sessions: ClaudeSessions
    let transcript: URL
    private var bump = 0

    init(staleAfter: TimeInterval = 600) throws {
        let dir = root.appendingPathComponent("sessions")
        transcript = root.appendingPathComponent("projects/-work-proj/sess.jsonl")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["sessionId": "sess", "pid": Int(getpid()), "cwd": "/work/proj"]).write(to: dir.appendingPathComponent("a.json"))
        let clock = clock
        sessions = ClaudeSessions(configDir: root, now: { clock.now }, alive: { _ in clock.alive }, staleAfter: staleAfter)
        try write(entry("user", "build it"))
    }

    func finish() { try? FileManager.default.removeItem(at: root) }

    /// A transcript line. `at` is when it was written, as the entry's own timestamp.
    func entry(_ type: String, _ text: String, at: Date? = nil, extra: [String: Any] = [:]) -> String {
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var object: [String: Any] = ["type": type, "timestamp": stamp.string(from: at ?? clock.now), "message": ["content": [["type": "text", "text": text]]]]
        object.merge(extra) { $1 }
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }

    /// The marker, then the entries Claude writes after it (neither is a message).
    func marker(_ text: String = "[Request interrupted by user]", at: Date? = nil) -> String {
        entry("user", text, at: at ?? clock.now.addingTimeInterval(1)) + "{\"type\":\"system\"}\n{\"type\":\"cost-state\"}\n"
    }

    func write(_ text: String) throws {
        if let handle = FileHandle(forWritingAtPath: transcript.path) {
            try handle.seekToEnd(); try handle.write(contentsOf: Data(text.utf8)); try handle.close()
        } else {
            try text.write(to: transcript, atomically: true, encoding: .utf8)
        }
        // Writes in the same instant would leave the modification time as it was.
        bump += 1
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(Double(bump))], ofItemAtPath: transcript.path)
    }

    @discardableResult
    func event(_ name: String, trigger: String? = nil, tool: String? = nil, input: [String: Any] = [:]) -> Bool {
        var body: [String: Any] = ["hook_event_name": name, "session_id": "sess", "cwd": "/work/proj", "transcript_path": transcript.path]
        if let trigger { body["trigger"] = trigger }
        if let tool { body["tool_name"] = tool; body["tool_input"] = input }
        return sessions.seen(body)
    }

    var state: ClaudeSession.State? { sessions.list.first?.state }
    var last: String? { sessions.list.first?.last }
    var title: String? { sessions.list.first?.title }
    var activity: String? { sessions.list.first?.activity }
}

@MainActor @Suite(.tags(.unit, .aiAgents)) struct ClaudeSessionStates {
    @Test func theHooksSayWhatASessionIsDoing() throws {
        let w = try World(); defer { w.finish() }
        #expect(!w.event("UserPromptSubmit") && w.state == .working)
        w.event("PreCompact", trigger: "auto")
        #expect(w.state == .compacting)
        w.event("PostCompact", trigger: "auto") // mid turn: the turn goes on
        #expect(w.state == .working)
        #expect(w.event("Stop") && w.state == .done) // a turn ended: the moment for the banner and sound
        #expect(!w.event("Stop")) // already idle: nothing ended
        w.event("PreCompact", trigger: "manual")
        #expect(w.state == .compacting)
        w.event("PostCompact", trigger: "manual") // a /compact typed by hand ends with no Stop
        #expect(w.state == .idle)
        w.event("UserPromptSubmit")
        w.event("SessionEnd")
        #expect(w.sessions.list.isEmpty)
    }

    @Test func aSessionWithARequestWaitingShowsAsWaiting() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        w.sessions.waiting = ["sess"]
        #expect(w.state == .waiting)
        w.sessions.waiting = []
        #expect(w.state == .working)
    }

    @Test func theListComesFromTheSessionFilesAndNamesTheProjectAndSource() throws {
        let w = try World(); defer { w.finish() }
        try w.write("{\"entrypoint\":\"claude-vscode\",\"cwd\":\"/work/proj\"}\n")
        w.sessions.scan() // no hook event yet: found from Claude's own file
        #expect(w.sessions.list == [ClaudeSession(id: "sess", project: "proj", source: .vscode, state: .idle, at: w.sessions.list[0].at, last: "build it", title: "build it")])
        #expect(w.sessions.pid(of: "sess") == Int(getpid()))
        w.clock.alive = false // its process is gone
        w.sessions.scan()
        #expect(w.sessions.list.isEmpty)
    }

    @Test func aSessionWithNoNewsForTenMinutesGoesIdle() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        w.sessions.scan()
        #expect(w.state == .working)
        w.clock.now = w.clock.now.addingTimeInterval(11 * 60)
        w.sessions.scan()
        #expect(w.state == .idle)
    }

    @Test func onChangeSpeaksOnlyWhenTheListReallyChanged() throws {
        let w = try World(); defer { w.finish() }
        var calls = 0
        w.sessions.onChange = { _ in calls += 1 }
        w.event("UserPromptSubmit")
        w.event("UserPromptSubmit")
        #expect(calls == 1) // the second changed nothing
    }
}

@MainActor @Suite(.tags(.unit, .aiAgents)) struct ClaudeInterrupts {
    @Test(arguments: ["[Request interrupted by user]", "[Request interrupted by user for tool use]"])
    func goesIdleOnTheMarkerEvenWithOtherEntriesAfterIt(text: String) throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        w.sessions.scan()
        #expect(w.state == .working) // the last message is a plain prompt
        try w.write(w.marker(text))
        w.sessions.scan()
        #expect(w.state == .idle)
    }

    @Test func staysWorkingForAQuietTranscriptAndForAMarkerOlderThanTheLastHookEvent() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        try w.write(w.entry("assistant", "still building"))
        w.sessions.scan(); w.sessions.scan()
        #expect(w.state == .working)
        try w.write(w.marker(at: w.clock.now.addingTimeInterval(-60))) // an earlier turn's
        w.sessions.scan()
        #expect(w.state == .working)
    }

    @Test func doesNotDecideWhileARequestIsWaitingAndDoesOnceItIsGone() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        w.sessions.waiting = ["sess"]
        try w.write(w.marker())
        w.sessions.scan()
        w.sessions.waiting = []
        #expect(w.state == .working) // not judged while it waited
        w.sessions.scan()
        #expect(w.state == .idle)
    }

    @Test func aSidechainMarkerIsNotTheSessions() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        try w.write(w.entry("user", "[Request interrupted by user]", at: w.clock.now.addingTimeInterval(1), extra: ["isSidechain": true]))
        w.sessions.scan()
        #expect(w.state == .working)
    }

    @Test func malformedJSONLTranscriptLinesAreIgnored() throws {
        let w = try World(); defer { w.finish() }
        try w.write("{not valid json\n" + w.entry("user", "still readable"))
        w.sessions.scan()
        #expect(w.last == "still readable")
    }
}

@MainActor @Suite(.tags(.unit, .aiAgents)) struct ClaudeLastMessage {
    @Test func isYourLastMessageOnOneLineCutTo120AndNeverTheMarkerOrACommandEcho() throws {
        let w = try World(); defer { w.finish() }
        w.sessions.scan()
        #expect(w.last == "build it")
        try w.write(w.entry("assistant", "ok") + w.entry("user", "two\nlines " + String(repeating: "x", count: 300)))
        w.sessions.scan()
        #expect(w.last?.count == 120 && w.last?.hasPrefix("two lines x") == true)
        try w.write(w.entry("user", "<command-name>/clear</command-name>") + w.marker())
        w.sessions.scan()
        #expect(w.last?.hasPrefix("two lines") == true)
    }
}

@MainActor @Suite(.tags(.unit, .aiAgents)) struct ClaudeArchiveAndFocus {
    private func session(_ id: String, at: Double) -> ClaudeSession {
        ClaudeSession(id: id, project: id, source: .cli, state: .idle, at: Date(timeIntervalSince1970: at), last: "")
    }

    @Test func archivedSessionsAreHiddenUntilTheyHaveNewActivity() {
        let list = [session("a", at: 100), session("b", at: 100)]
        #expect(ClaudeArchive.visible(list, archived: ["a": 150]).map(\.id) == ["b"])
        #expect(ClaudeArchive.visible(list, archived: ["a": 100]).map(\.id) == ["b"]) // archived at its last activity
        #expect(ClaudeArchive.visible([session("a", at: 200), session("b", at: 100)], archived: ["a": 150]).map(\.id) == ["a", "b"]) // news
    }

    @Test func archivingForgetsWhatIsOverAMonthOldAndTheStoreKeepsIt() {
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        let next = ClaudeArchive.archiving("new", in: ["old": now.timeIntervalSince1970 - 31 * 86_400, "recent": now.timeIntervalSince1970 - 86_400], now: now)
        #expect(Set(next.keys) == ["new", "recent"])
        var data = StoreData()
        #expect(data.claudeArchived.isEmpty)
        data.claudeArchived = next
        #expect(data.claudeArchived == next)
    }

    private let ps = """
      4242   500 /Users/me/.local/share/claude/versions/2.1
       500   400 /bin/zsh
       400   300 /Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)
       300     1 /Applications/Visual Studio Code.app/Contents/MacOS/Electron
       900     1 /usr/bin/claude
    """

    @Test func theOwningAppIsTheFirstAppBundleUpTheProcessTreeSpacesAndAll() {
        #expect(ClaudeFocus.appPath(pid: 4242, ps: ps) == "/Applications/Visual Studio Code.app")
    }

    @Test func noAppAboveMeansNoPathAndSoDoesAnUnknownProcess() {
        #expect(ClaudeFocus.appPath(pid: 900, ps: ps) == nil)
        #expect(ClaudeFocus.appPath(pid: 31337, ps: ps) == nil)
        #expect(ClaudeFocus.appPath(pid: 4242, ps: "") == nil)
    }
}

// Spec 0042: a session is named by its title and shows the tool it is running.
@MainActor @Suite(.tags(.unit, .aiAgents)) struct ClaudeTitleAndActivity {
    @Test func theTitleIsTheNewestAiTitleElseTheFirstMessageCutTo50ElseTheFolder() throws {
        let w = try World(); defer { w.finish() }
        w.sessions.scan()
        #expect(w.title == "build it") // the first message (World writes it)
        try w.write("{\"type\":\"ai-title\",\"aiTitle\":\"Old name\"}\n" + w.entry("assistant", "ok") + "{\"type\":\"ai-title\",\"aiTitle\":\"New name\"}\n")
        w.sessions.scan()
        #expect(w.title == "New name") // retitled: the newest wins
        let empty = try World(); defer { empty.finish() }
        try FileManager.default.removeItem(at: empty.transcript)
        empty.sessions.scan()
        #expect(empty.title == "proj")
    }

    @Test func aLongFirstMessageIsCutTo50AndAnEchoIsNotAMessage() throws {
        let w = try World(); defer { w.finish() }
        try FileManager.default.removeItem(at: w.transcript) // start over with these two lines only
        try w.write(w.entry("user", "<command-name>/clear</command-name>") + w.entry("user", String(repeating: "word ", count: 30)))
        w.sessions.scan()
        #expect(w.title?.count == 50 && w.title?.hasPrefix("word word") == true)
    }

    @Test func theToolShowsWhileWorkingAndClearsOnPostToolUseStopAndInterrupt() throws {
        let w = try World(); defer { w.finish() }
        w.event("UserPromptSubmit")
        #expect(w.activity == "")
        w.event("PreToolUse", tool: "Bash", input: ["command": "swift test"])
        #expect(w.activity == "Bash: swift test")
        w.event("PostToolUse", tool: "Bash", input: ["command": "swift test"])
        #expect(w.activity == "")
        w.event("PreToolUse", tool: "Read", input: ["file_path": "/work/proj/a.swift"])
        #expect(w.activity == "Read: a.swift")
        w.event("Stop")
        #expect(w.activity == "")
        w.event("UserPromptSubmit")
        w.event("PreToolUse", tool: "Bash", input: ["command": "sleep 99"])
        try w.write(w.marker()) // Esc: no hook event, the transcript says so
        w.sessions.scan()
        #expect(w.state == .idle && w.activity == "")
    }
}

@Suite(.tags(.unit, .aiAgents)) struct ClaudeActivityText {
    @Test(arguments: [
        ("Bash", ["command": "swift   test\n  -v"], "Bash: swift test -v"),
        ("Edit", ["file_path": "/a/b/ClaudeViews.swift"], "Edit: ClaudeViews.swift"),
        ("Grep", ["pattern": "onTurnEnd"], "Grep: onTurnEnd"),
        ("WebFetch", ["url": "https://x.dev/a"], "WebFetch: https://x.dev/a"),
        ("mcp__claude_ai_Slack__send_message", ["channel": "c"], "send_message"),
        ("TodoWrite", ["todos": "x"], "TodoWrite"),
    ])
    func formatsTheToolInputPerTool(tool: String, input: [String: String], text: String) {
        #expect(ClaudeActivity.describe(tool: tool, input: input) == text)
    }

    @Test func aLongCommandIsCut() {
        #expect(ClaudeActivity.describe(tool: "Bash", input: ["command": String(repeating: "x", count: 500)]).count == 100)
    }
}

@Suite(.tags(.unit, .aiAgents))
struct ClaudeProviderSessionsUnitTests {

@Test func antigravityListsRunningAndRecentTopLevelConversations() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("conversation_summaries.db")
    let sql = """
        CREATE TABLE conversation_summaries (conversation_id text, title text, preview text, workspace_uris text, status text, last_modified_time datetime, not_fully_idle numeric, killed numeric, nesting_depth integer);
        INSERT INTO conversation_summaries VALUES
          ('run', 'Fix tests', '', '["file:///Users/me/web"]', 'CASCADE_RUN_STATUS_RUNNING', '2020-01-01 00:00:00.5+00:00', 1, 0, 0),
          ('recent', '', 'Say hi to the world', '[]', 'CASCADE_RUN_STATUS_IDLE', '2026-12-02 09:30:00.123456+00:00', 0, 0, 0),
          ('old', 'Old', '', '[]', 'CASCADE_RUN_STATUS_IDLE', '2026-12-01 00:00:00+00:00', 0, 0, 0),
          ('child', 'Sub', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', '2026-12-02 09:30:00+00:00', 1, 0, 1),
          ('dead', 'Killed', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', '2026-12-02 09:30:00+00:00', 1, 1, 0);
        """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    task.arguments = [db.path, sql]
    try task.run(); task.waitUntilExit()
    let now = ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z")!
    let list = AntigravitySessions.read(db, now: now)
    #expect(list.map(\.id) == ["recent", "run"])
    #expect(list[1].state == .working && list[1].project == "web" && list[1].title == "Fix tests" && list[1].source == .antigravity)
    #expect(list[0].title == "Say hi to the world" && list[0].state == .idle)
}

@Test func antigravityReadsWalDatabaseWithoutWalFiles() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("conversation_summaries.db")
    let sql = """
        PRAGMA journal_mode=WAL;
        CREATE TABLE conversation_summaries (conversation_id text, title text, preview text, workspace_uris text, status text, last_modified_time datetime, not_fully_idle numeric, killed numeric, nesting_depth integer);
        INSERT INTO conversation_summaries VALUES ('wal1', 'WAL chat', '', '["file:///Users/me/proj"]', 'CASCADE_RUN_STATUS_RUNNING', '2026-12-02 09:30:00+00:00', 1, 0, 0);
        """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    task.arguments = [db.path, sql]
    try task.run(); task.waitUntilExit()
    try? FileManager.default.removeItem(atPath: db.path + "-wal")
    try? FileManager.default.removeItem(atPath: db.path + "-shm")

    let now = ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z")!
    let list = AntigravitySessions.read(db, now: now)
    #expect(list.map(\.id) == ["wal1"])
    #expect(list.first?.title == "WAL chat" && list.first?.state == .working)
}

@Test func antigravityFinishedTurns() {
    func s(_ id: String, _ state: ClaudeSession.State, _ at: Double) -> ClaudeSession {
        ClaudeSession(id: id, project: "web", source: .antigravity, state: state, at: Date(timeIntervalSince1970: at), last: "", title: id)
    }
    // Seen running, now idle: finished. A quick turn between two polls (idle both times, newer): finished.
    let old = [s("run", .working, 1), s("quick", .idle, 1), s("still", .working, 1), s("quiet", .idle, 1)]
    let new = [s("run", .idle, 2), s("quick", .idle, 3), s("still", .working, 2), s("quiet", .idle, 1), s("brandnew", .idle, 5)]
    #expect(AntigravitySessions.finished(old: old, new: new).map(\.id) == ["run", "quick"])
    // The first poll after launch announces nothing.
    #expect(AntigravitySessions.finished(old: [], new: new).isEmpty)
}

@Test func codexReadsRecentThreadsWithTitlesAndSources() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("state_5.sqlite")
    let now = ISO8601DateFormatter().date(from: "2026-12-02T10:00:00Z")!
    let ms = Int(now.timeIntervalSince1970 * 1000)
    let sql = """
        CREATE TABLE threads (id TEXT, name TEXT, title TEXT, first_user_message TEXT, cwd TEXT, source TEXT, originator TEXT, updated_at_ms INTEGER, archived INTEGER);
        INSERT INTO threads VALUES ('desk', 'Fix login', 'fix it', 'fix it', '/Users/me/web', 'vscode', 'Codex Desktop', \(ms - 60_000), 0);
        INSERT INTO threads VALUES ('cli', NULL, '', 'run   the tests', '/Users/me/api', 'cli', 'codex_cli_rs', \(ms - 120_000), 0);
        INSERT INTO threads VALUES ('old', 'Old', 'Old', '', '/x', 'cli', '', \(ms - 7_200_000), 0);
        INSERT INTO threads VALUES ('kept', 'Long run', '', '', '/x', 'cli', '', \(ms - 7_200_000), 0);
        INSERT INTO threads VALUES ('arch', 'Archived', '', '', '/x', 'cli', '', \(ms), 1);
        INSERT INTO threads VALUES ('sub', 'Sub', '', '', '/x', '{"subagent":"guardian"}', '', \(ms), 0);
        INSERT INTO threads VALUES ('exec', 'Exec', '', '', '/x', 'exec', '', \(ms), 0);
        """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    task.arguments = [db.path, sql]
    try task.run(); task.waitUntilExit()
    let list = CodexSessions.read(db, now: now, keep: ["kept"])
    #expect(list.map(\.id) == ["desk", "cli", "kept"])
    #expect(list[0].title == "Fix login" && list[0].project == "web" && list[0].source == .codex && list[0].state == .idle)
    #expect(list[1].title == "run the tests" && list[1].source == .codexCLI)
}

@Test func codexSourceComesFromTheConversationFileUnderItsHome() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sessions = home.appendingPathComponent("sessions/2026/12/02")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }
    let cli = sessions.appendingPathComponent("a.jsonl"), desk = sessions.appendingPathComponent("b.jsonl")
    try #"{"type":"session_meta","payload":{"source":"cli"}}"#.write(to: cli, atomically: true, encoding: .utf8)
    try #"{"type":"session_meta","payload":{"source":"vscode","originator":"Codex Desktop"}}"#.write(to: desk, atomically: true, encoding: .utf8)
    #expect(CodexSessions.source(transcript: cli.path, home: home) == .codexCLI)
    #expect(CodexSessions.source(transcript: desk.path, home: home) == .codex)
    #expect(CodexSessions.source(transcript: "/etc/passwd", home: home) == .unknown)
    #expect(CodexSessions.source(transcript: "", home: home) == .unknown)
}

@Test func antigravityMetadataResolvesNestedSubagentHierarchy() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("conversation_summaries.db")
    let sql = """
        CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT, preview TEXT, workspace_uris TEXT, status TEXT, parent_conversation_id TEXT, nesting_depth INTEGER, killed INTEGER, not_fully_idle INTEGER, last_modified_time TEXT);
        INSERT INTO conversation_summaries VALUES ('root', 'Main Task', '', '["file:///Users/me/catNotch"]', 'CASCADE_RUN_STATUS_RUNNING', '', 0, 0, 0, '2026-12-02T10:00:00Z');
        INSERT INTO conversation_summaries VALUES ('sub1', 'Sub 1', '', '["file:///Users/me/catNotch"]', 'CASCADE_RUN_STATUS_IDLE', 'root', 1, 0, 0, '2026-12-02T10:00:01Z');
        INSERT INTO conversation_summaries VALUES ('sub2', 'Sub 2', '', '["file:///Users/me/catNotch"]', 'CASCADE_RUN_STATUS_IDLE', 'sub1', 2, 0, 0, '2026-12-02T10:00:02Z');
        """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    task.arguments = [db.path, sql]
    try task.run(); task.waitUntilExit()

    let meta = try #require(AntigravitySessions.metadata(for: "sub2", db: db))
    #expect(meta.title == "Sub 2")
    #expect(meta.project == "catNotch")
    #expect(meta.parentConversationId == "sub1")
    #expect(meta.nestingDepth == 2)
    #expect(meta.ancestors.map(\.childId) == ["sub2", "sub1"])
    #expect(meta.ancestors.map(\.parentId) == ["sub1", "root"])
}

@Test func codexMetadataResolvesSubagentThreadSpawnAndTranscriptFallback() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let sessions = dir.appendingPathComponent("sessions/2026/12/02")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = dir.appendingPathComponent("state_5.sqlite")
    let subSource = #"{"subagent":{"thread_spawn":{"parent_thread_id":"root-t","depth":1,"agent_nickname":"Reviewer","agent_role":"explorer"}}}"#
    let sql = """
        CREATE TABLE threads (id TEXT PRIMARY KEY, name TEXT, title TEXT, first_user_message TEXT, cwd TEXT, source TEXT, originator TEXT, updated_at_ms INTEGER, archived INTEGER, agent_nickname TEXT, agent_role TEXT, attached_thread_parent_id TEXT);
        INSERT INTO threads VALUES ('root-t', 'Main', 'Main', '', '/Users/me/catNotch', 'cli', 'codex_cli_rs', 1000, 0, NULL, NULL, NULL);
        INSERT INTO threads VALUES ('sub-t', NULL, '', '', '/Users/me/catNotch', '\(subSource)', 'codex_cli_rs', 1001, 0, 'Reviewer', 'explorer', NULL);
        INSERT INTO threads VALUES ('sub-attached', 'Attached', '', '', '/Users/me/catNotch', 'vscode', 'Codex Desktop', 1002, 0, NULL, NULL, 'sub-t');
        """
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
    task.arguments = [db.path, sql]
    try task.run(); task.waitUntilExit()

    let subMeta = try #require(CodexSessions.metadata(for: "sub-t", db: db, home: dir))
    #expect(subMeta.isSubagent == true)
    #expect(subMeta.source == .codexCLI)
    #expect(subMeta.parentThreadId == "root-t")
    #expect(subMeta.title == "Reviewer")
    #expect(subMeta.project == "catNotch")

    let attachedMeta = try #require(CodexSessions.metadata(for: "sub-attached", db: db, home: dir))
    #expect(attachedMeta.isSubagent == true)
    #expect(attachedMeta.parentThreadId == "sub-t")
    #expect(attachedMeta.ancestors.map(\.parentId) == ["sub-t", "root-t"])

    // Transcript fallback when DB row is absent.
    let rollout = sessions.appendingPathComponent("sub.jsonl")
    try #"{"type":"session_meta","payload":{"id":"t-only","cwd":"/Users/me/catNotch","source":{"subagent":{"thread_spawn":{"parent_thread_id":"root-t","agent_nickname":"Worker"}}}}}"#
        .write(to: rollout, atomically: true, encoding: .utf8)
    let fallbackMeta = try #require(CodexSessions.metadata(for: "t-only", transcript: rollout.path, db: db, home: dir))
    #expect(fallbackMeta.isSubagent == true)
    #expect(fallbackMeta.parentThreadId == "root-t")
    #expect(fallbackMeta.title == "Worker")

    // Missing metadata returns nil.
    #expect(CodexSessions.metadata(for: "missing", db: db, home: dir) == nil)
}

@Test func corruptSQLiteDatabasesReturnEmptySafely() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let agyDB = dir.appendingPathComponent("conversation_summaries.db")
    let codexDB = dir.appendingPathComponent("state_5.sqlite")
    try Data("not a sqlite database".utf8).write(to: agyDB)
    try Data("corrupt sqlite bytes".utf8).write(to: codexDB)

    let now = Date()
    #expect(AntigravitySessions.read(agyDB, now: now).isEmpty)
    #expect(CodexSessions.read(codexDB, now: now, keep: []).isEmpty)
}
}
