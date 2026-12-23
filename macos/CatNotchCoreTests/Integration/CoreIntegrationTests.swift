import Darwin
import Foundation
import Testing
@testable import CatNotchCore

@MainActor
@Suite(.serialized, .tags(.integration))
struct CoreIntegrationTests {
    // MARK: - Helpers

    private static func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        close(fd)
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    private static func postEvent(port: Int, token: String, body: [String: Any]) async -> Int {
        let payload = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return await withCheckedContinuation { (done: CheckedContinuation<Int, Never>) in
            DispatchQueue.global().async {
                done.resume(returning: {
                    let fd = socket(AF_INET, SOCK_STREAM, 0)
                    defer { close(fd) }
                    var on: Int32 = 1
                    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                    var addr = sockaddr_in()
                    addr.sin_family = sa_family_t(AF_INET)
                    addr.sin_port = in_port_t(port).bigEndian
                    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
                    var timeout = timeval(tv_sec: 5, tv_usec: 0)
                    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                    let connected = withUnsafePointer(to: &addr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                    guard connected == 0 else { return 0 }
                    let head = "POST /desknotch/event HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\nAuthorization: Bearer \(token)\r\n\r\n"
                    let request = Data(head.utf8) + payload
                    _ = request.withUnsafeBytes { send(fd, $0.baseAddress, request.count, 0) }
                    var received = Data()
                    var chunk = [UInt8](repeating: 0, count: 4096)
                    while true {
                        let n = recv(fd, &chunk, chunk.count, 0)
                        if n <= 0 { break }
                        received.append(chunk, count: n)
                    }
                    let text = String(decoding: received, as: UTF8.self)
                    guard let line = text.split(separator: "\r\n").first,
                          let status = Int(line.split(separator: " ")[1]) else { return 0 }
                    return status
                }())
            }
        }
    }

    private static func runDittoZip(source: URL, destinationZip: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", source.path, destinationZip.path]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // MARK: - Tests

    @Test func claudeHooksAndSessionsEndToEndEventFlow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let claudeDir = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        let store = CatNotchStore(
            directory: root.appendingPathComponent("CatNotch"),
            legacyDirectory: root.appendingPathComponent("DeskNotch")
        )
        let token = "integration-token"
        store.update {
            $0.claudeHooks = ClaudeHooksSetting(enabled: true, token: token, port: Self.freePort())
        }

        let hooks = ClaudeHooks(
            store: store,
            configDir: claudeDir,
            isTerminalInFront: { _ in false },
            antigravityFile: root.appendingPathComponent("gemini/hooks.json"),
            codexFile: root.appendingPathComponent("codex/hooks.json"),
            codexScript: root.appendingPathComponent("CatNotch/codex-hook")
        )
        defer { _ = hooks.disable() }

        var turnEnds: [(id: String, title: String)] = []
        hooks.onTurnEnd = { id, title in turnEnds.append((id, title)) }

        await hooks.start()
        #expect(hooks.isRunning)

        let sessionID = "sess-int-1"
        let s1 = await Self.postEvent(port: hooks.port, token: token, body: [
            "hook_event_name": "UserPromptSubmit",
            "session_id": sessionID,
            "cwd": "/tmp/project-alpha",
        ])
        #expect(s1 == 200)
        #expect(hooks.sessions.list.first(where: { $0.id == sessionID })?.state == .working)
        #expect(turnEnds.isEmpty)

        let s2 = await Self.postEvent(port: hooks.port, token: token, body: [
            "hook_event_name": "PreToolUse",
            "session_id": sessionID,
            "tool_name": "Bash",
            "tool_input": ["command": "swift test"],
        ])
        #expect(s2 == 200)
        #expect(hooks.sessions.list.first(where: { $0.id == sessionID })?.state == .working)

        let s3 = await Self.postEvent(port: hooks.port, token: token, body: [
            "hook_event_name": "PostToolUse",
            "session_id": sessionID,
            "tool_name": "Bash",
            "tool_input": ["command": "swift test"],
        ])
        #expect(s3 == 200)
        #expect(!hooks.sessions.done.contains(sessionID))
        #expect(turnEnds.isEmpty)

        let s4 = await Self.postEvent(port: hooks.port, token: token, body: [
            "hook_event_name": "Stop",
            "session_id": sessionID,
        ])
        #expect(s4 == 200)
        #expect(hooks.sessions.list.first(where: { $0.id == sessionID })?.state == .done)
        #expect(hooks.sessions.done.contains(sessionID))
        #expect(turnEnds.count == 1)
        #expect(turnEnds.first?.id == sessionID)

        let s5 = await Self.postEvent(port: hooks.port, token: token, body: [
            "hook_event_name": "SessionEnd",
            "session_id": sessionID,
        ])
        #expect(s5 == 200)
        #expect(hooks.sessions.list.isEmpty)
        #expect(!hooks.sessions.done.contains(sessionID))
    }

    @Test func storeTasksFocusTimerAndAgendaPersistence() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let dir = root.appendingPathComponent("CatNotch")
        let legacy = root.appendingPathComponent("DeskNotch")
        let store = CatNotchStore(directory: dir, legacyDirectory: legacy)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let todayKey = Agenda.dayKey(now, calendar: calendar)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
        let tomorrowKey = Agenda.dayKey(tomorrow, calendar: calendar)

        store.addTask("Write integration tests", due: todayKey)
        store.addTask("Review PR", due: tomorrowKey)
        #expect(store.data.openTasks.count == 2)

        let firstID = try #require(store.data.tasks.first?.id)
        store.toggleTask(firstID)
        #expect(store.data.openTasks.count == 1)
        #expect(store.data.doneTasks.count == 1)

        var timer = FocusTimer()
        timer.start(minutes: 25, at: now)
        #expect(timer.phase == .running)
        let tickResult = timer.tick(at: now.addingTimeInterval(25 * 60))
        let finished = try #require(tickResult)
        #expect(timer.phase == .finished)
        store.logFocus(finished, now: now.addingTimeInterval(25 * 60))

        let reloaded = CatNotchStore(directory: dir, legacyDirectory: legacy)
        #expect(reloaded.data.tasks.count == 2)
        #expect(reloaded.data.doneTasks.first?.dueLabel(now: now, calendar: calendar) == "Today")
        #expect(reloaded.data.openTasks.first?.dueLabel(now: now, calendar: calendar) == "Tomorrow")

        let todayFocus = reloaded.data.focusToday(now: now, calendar: calendar)
        #expect(todayFocus.sessions == 1)
        #expect(todayFocus.minutes == 25)
    }

    @Test func updateSchedulerFeedVerifyAndInstallSwap() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let installDir = root.appendingPathComponent("Applications")
        let installedApp = installDir.appendingPathComponent("CatNotch.app")
        try FileManager.default.createDirectory(at: installedApp, withIntermediateDirectories: true)
        try Data("v1".utf8).write(to: installedApp.appendingPathComponent("version.txt"))

        let stagingDir = root.appendingPathComponent("Staging")
        let nextApp = stagingDir.appendingPathComponent("CatNotch.app")
        try FileManager.default.createDirectory(at: nextApp, withIntermediateDirectories: true)
        try Data("v2".utf8).write(to: nextApp.appendingPathComponent("version.txt"))

        let zipURL = root.appendingPathComponent("CatNotch-2.1.0-arm64-mac.zip")
        #expect(Self.runDittoZip(source: nextApp, destinationZip: zipURL))

        let sha = try UpdateInstall.sha512(of: zipURL)
        let yaml = """
        version: 2.1.0
        files:
          - url: CatNotch-2.1.0-arm64-mac.zip
            sha512: \(sha)
        """
        let parsed = try UpdateFeed.parse(yaml)

        let store = CatNotchStore(
            directory: root.appendingPathComponent("CatNotch"),
            legacyDirectory: root.appendingPathComponent("DeskNotch")
        )
        let scheduler = UpdateScheduler(
            store: store,
            clock: UpdateClock(now: { Date(timeIntervalSince1970: 1_790_000_000) }, sleep: { _ in }),
            isOnline: true,
            fetcher: { .available(version: parsed.version, zip: parsed.zip) }
        )

        await scheduler.checkNow(manual: true)
        #expect(scheduler.state == .available(version: "2.1.0"))

        scheduler.setInstallState(.installing)
        try UpdateInstall.install(zip: zipURL, sha512: parsed.zip.sha512, installed: installedApp)
        scheduler.setInstallState(.installed(version: parsed.version))

        #expect(scheduler.state == .installed(version: "2.1.0"))
        let swappedVersion = try String(contentsOf: installedApp.appendingPathComponent("version.txt"), encoding: .utf8)
        #expect(swappedVersion == "v2")
        #expect(!FileManager.default.fileExists(atPath: installDir.appendingPathComponent(".catnotch-update").path))
        #expect(!FileManager.default.fileExists(atPath: installDir.appendingPathComponent(".CatNotch.app.old").path))
    }

    @Test func onboardingDraftApplyToStoreAndSyncHookSettings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeDir = root.appendingPathComponent("CatNotch")
        let legacyDir = root.appendingPathComponent("DeskNotch")
        let claudeDir = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        let store = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
        let draft = OnboardingDraft(
            features: [.aiAgents, .files, .focus],
            usageProviders: [.claude],
            hookApps: [.claude],
            style: .glass,
            flavor: .frappe,
            companion: .catppuccin
        )

        store.update { draft.apply(to: &$0) }
        store.update {
            $0.claudeHooks.token = "onboard-token"
            $0.claudeHooks.port = Self.freePort()
        }

        let hooks = ClaudeHooks(
            store: store,
            configDir: claudeDir,
            antigravityFile: root.appendingPathComponent("gemini/hooks.json"),
            codexFile: root.appendingPathComponent("codex/hooks.json"),
            codexScript: root.appendingPathComponent("CatNotch/codex-hook")
        )
        defer { _ = hooks.disable() }

        let result = await hooks.enable()
        #expect(result == .ok)

        let reloaded = CatNotchStore(directory: storeDir, legacyDirectory: legacyDir)
        #expect(reloaded.data.hasCompletedWelcome)
        #expect(reloaded.data.showClaude)
        #expect(reloaded.data.showFiles)
        #expect(reloaded.data.showDesk)
        #expect(!reloaded.data.showCalendar)
        #expect(reloaded.data.notchStyle == .glass)
        #expect(reloaded.data.notchFlavor == .frappe)
        #expect(reloaded.data.claudeHooks.enabled)

        let settingsData = try Data(contentsOf: claudeDir.appendingPathComponent("settings.json"))
        let json = try #require(JSONSerialization.jsonObject(with: settingsData) as? [String: Any])
        let hookMap = try #require(json["hooks"] as? [String: Any])
        #expect(hookMap["PermissionRequest"] != nil)
        #expect(hookMap["Stop"] != nil)
    }
}
