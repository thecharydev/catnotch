import Foundation

/// The system sounds Claude may play, by name. Never a path: a name outside this list is not a sound.
public enum ClaudeSounds {
    public static let all = ["Pop", "Ping", "Tink", "Glass", "Blow", "Bottle", "Frog", "Funk", "Hero", "Morse", "Purr", "Sosumi", "Submarine", "Basso"]

    public static func url(_ name: String) -> URL? {
        all.contains(name) ? URL(fileURLWithPath: "/System/Library/Sounds/\(name).aiff") : nil
    }
}

/// What Settings saved about the Claude hook server: on or off, the secret the hooks send, the port last used, and the
/// sound for a request that needs you (nil: silent). Kept under `claudeHooks` in the store settings.
public struct ClaudeHooksSetting: Equatable, Sendable {
    public var enabled: Bool
    public var token: String
    public var port: Int
    public var sound: String?
    /// Antigravity approvals on the Notch (spec 0048), on the same server and token.
    public var antigravity: Bool
    /// The sound when an Antigravity turn finishes (nil: silent).
    public var antigravitySound: String?
    /// Codex on the Notch (specs 0050, 0052), and the sound when a Codex turn finishes.
    public var codex: Bool
    public var codexSound: String?
    /// How parent and sub-agent completion notifications behave.
    public var completionMode: AgentCompletionNotificationMode

    public init(enabled: Bool = false, token: String = "", port: Int = ClaudeSettingsFile.basePort, sound: String? = nil, antigravity: Bool = false,
                antigravitySound: String? = nil, codex: Bool = false, codexSound: String? = nil,
                completionMode: AgentCompletionNotificationMode = .smart) {
        self.enabled = enabled; self.token = token; self.port = port; self.sound = sound; self.antigravity = antigravity; self.antigravitySound = antigravitySound
        self.codex = codex; self.codexSound = codexSound; self.completionMode = completionMode
    }
}

extension StoreData {
    public var claudeHooks: ClaudeHooksSetting {
        get {
            guard case .object(let o)? = settings["claudeHooks"] else { return ClaudeHooksSetting() }
            var s = ClaudeHooksSetting()
            if case .bool(let v)? = o["enabled"] { s.enabled = v }
            if case .string(let v)? = o["token"] { s.token = v }
            if case .number(let v)? = o["port"], v >= 1024, v <= 65535 { s.port = Int(v) }
            if case .string(let v)? = o["sound"], ClaudeSounds.url(v) != nil { s.sound = v }
            if case .bool(let v)? = o["antigravity"] { s.antigravity = v }
            if case .string(let v)? = o["antigravitySound"], ClaudeSounds.url(v) != nil { s.antigravitySound = v }
            if case .bool(let v)? = o["codex"] { s.codex = v }
            if case .string(let v)? = o["codexSound"], ClaudeSounds.url(v) != nil { s.codexSound = v }
            if case .string(let v)? = o["completionMode"], let mode = AgentCompletionNotificationMode(rawValue: v) { s.completionMode = mode }
            return s
        }
        set {
            var o: [String: JSONValue] = ["enabled": .bool(newValue.enabled), "token": .string(newValue.token), "port": .number(Double(newValue.port)),
                                          "antigravity": .bool(newValue.antigravity), "codex": .bool(newValue.codex),
                                          "completionMode": .string(newValue.completionMode.rawValue)]
            if let sound = newValue.sound, ClaudeSounds.url(sound) != nil { o["sound"] = .string(sound) }
            if let sound = newValue.antigravitySound, ClaudeSounds.url(sound) != nil { o["antigravitySound"] = .string(sound) }
            if let sound = newValue.codexSound, ClaudeSounds.url(sound) != nil { o["codexSound"] = .string(sound) }
            settings["claudeHooks"] = .object(o)
        }
    }
}

/// Our hook entries in Claude Code's `settings.json`, added and removed without touching anything else in the file.
public enum ClaudeSettingsFile {
    public static let basePort = 47821
    /// Much longer than the server's own 60 s timer (which pauses while hovering or typing), so the server governs expiry.
    static let hookTimeout = 600
    /// Events that only report (for the Claude page), so they get an empty reply at once and a short timeout.
    static let reporting = ["SessionEnd", "UserPromptSubmit", "Stop", "SubagentStart", "SubagentStop", "PreCompact", "PostCompact", "PostToolUse", "PreToolUse"]
    static let reportTimeout = 5
    /// Events whose entries we write.
    static let events = ["PermissionRequest"] + reporting

    enum Failure: Error { case invalid, write }

    private static func isOurs(_ hook: Any) -> Bool {
        guard let h = hook as? [String: Any], h["type"] as? String == "http", let url = h["url"] as? String else { return false }
        return url.range(of: #"^http://127\.0\.0\.1:\d+/desknotch/"#, options: .regularExpression) != nil
    }

    private static func entry(_ route: String, port: Int, token: String, timeout: Int = hookTimeout) -> [String: Any] {
        ["type": "http", "url": "http://127.0.0.1:\(port)/desknotch/\(route)", "timeout": timeout, "headers": ["Authorization": "Bearer \(token)"]]
    }

    /// Adds our entries (for the live port), or with `add` false removes them. Every other key stays as it was.
    /// Throws `invalid` for a file that is not a JSON object: nothing is written then.
    static func edit(_ file: URL, add: Bool, port: Int, token: String) throws {
        let file = try settingsTarget(file)
        var text = ""
        do {
            text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            if !add { return }
        }
        var root: [String: Any] = [:]
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { throw Failure.invalid }
            root = object
        }

        var hooks = root["hooks"] as? [String: Any] ?? [:]
        var wanted: [String: [[String: Any]]] = add ? [
            "PermissionRequest": [["hooks": [entry("permission", port: port, token: token)]]],
        ] : [:]
        if add {
            for event in reporting { wanted[event] = [["hooks": [entry("event", port: port, token: token, timeout: reportTimeout)]]] }
            // The question is held for an answer; every other tool call is only reported (spec 0042).
            wanted["PreToolUse"] = [["matcher": "AskUserQuestion", "hooks": [entry("question", port: port, token: token)]]] + wanted["PreToolUse"]!
        }
        for event in events {
            var kept: [Any] = []
            // Take our hooks out of every group; a group left empty by that goes too.
            for item in hooks[event] as? [Any] ?? [] {
                guard var group = item as? [String: Any], let inside = group["hooks"] as? [Any], inside.contains(where: isOurs) else { kept.append(item); continue }
                let rest = inside.filter { !isOurs($0) }
                if !rest.isEmpty { group["hooks"] = rest; kept.append(group) }
            }
            kept += wanted[event] ?? []
            hooks[event] = kept.isEmpty ? nil : kept
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks

        do {
            var out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            out.append(10)
            if out == Data(text.utf8) { return } // already right (every launch re-syncs): leave the user's file untouched
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // One backup, the first time: never overwritten after that.
            let backup = URL(fileURLWithPath: file.path + ".deskNotch.bak")
            if !text.isEmpty && !FileManager.default.fileExists(atPath: backup.path) { try Data(text.utf8).write(to: backup) }
            try out.write(to: file, options: .atomic)
        } catch {
            throw Failure.write
        }
    }

    /// Resolve the final link explicitly: resolvingSymlinksInPath leaves dangling links unchanged.
    private static func settingsTarget(_ path: URL) throws -> URL {
        var file = path
        var visited: Set<String> = []
        while true {
            file = file.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(file.lastPathComponent).standardizedFileURL
            guard visited.insert(file.path).inserted else { throw CocoaError(.fileReadUnknown) }
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                return file
            }
            guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else { return file }
            let destination = try FileManager.default.destinationOfSymbolicLink(atPath: file.path)
            file = destination.hasPrefix("/") ? URL(fileURLWithPath: destination)
                : file.deletingLastPathComponent().appendingPathComponent(destination)
        }
    }
}

/// Our entry in Antigravity's `~/.gemini/config/hooks.json` (spec 0048): a `PreToolUse` hook on commands and file writes
/// that hands the call to the server with `curl`. Antigravity hooks are command only. Every other entry stays as it was.
public enum AntigravityHooksFile {
    static let name = "catnotch"
    /// Longer than the server's own 30 s, so its reply always arrives first.
    static let timeout = 35
    /// Every tool: the server picks what to hold (`ClaudeHooks.agyHeld`), so a renamed tool still reaches it.
    static let tools = ""

    public static var standard: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/hooks.json")
    }

    /// The hook command. Server down or any error: `allow`, which leaves the call to Antigravity's own policy.
    static func command(port: Int, token: String) -> String {
        "curl -sf -m 34 -X POST -H 'Authorization: Bearer \(token)' -H 'Content-Type: application/json' --data-binary @- "
            + "http://127.0.0.1:\(port)/desknotch/antigravity || echo '{\"decision\":\"allow\"}'"
    }

    /// Non-blocking reporting hook (`PostToolUse`, `Stop`) for session activity and instant finished alerts.
    static func reportCommand(port: Int, token: String) -> String {
        "curl -sf -m 4 -X POST -H 'Authorization: Bearer \(token)' -H 'Content-Type: application/json' --data-binary @- "
            + "http://127.0.0.1:\(port)/desknotch/antigravity || echo '{}'"
    }

    /// Adds our entry (for the live port), or with `add` false removes it. Throws `invalid` for a file that is not a JSON object.
    static func edit(_ file: URL, add: Bool, port: Int, token: String) throws {
        var text = ""
        if let data = try? Data(contentsOf: file) { text = String(decoding: data, as: UTF8.self) } else if !add { return }
        var root: [String: Any] = [:]
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { throw ClaudeSettingsFile.Failure.invalid }
            root = object
        }
        let report = reportCommand(port: port, token: token)
        root[name] = add ? [
            "PreToolUse": [["matcher": tools, "hooks": [["type": "command", "command": command(port: port, token: token), "timeout": timeout]]]],
            "PostToolUse": [["matcher": tools, "hooks": [["type": "command", "command": report, "timeout": ClaudeSettingsFile.reportTimeout]]]],
            "Stop": [["type": "command", "command": report, "timeout": ClaudeSettingsFile.reportTimeout]],
        ] : nil
        do {
            var out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            out.append(10)
            if out == Data(text.utf8) { return }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try out.write(to: file, options: .atomic)
        } catch {
            throw ClaudeSettingsFile.Failure.write
        }
    }
}

/// Our entries in Codex's `hooks.json` (specs 0050, 0052). Codex command hooks
/// must be trusted once in Codex, and that trust is lost when the command changes. So the entry only names a script at a fixed
/// path, and the live port and token go in the script, rewritten on every launch.
public enum CodexHooksFile {
    /// Longer than the server's own 60 s, so its reply always arrives first.
    static let timeout = 65

    /// `$CODEX_HOME/hooks.json`, else `~/.codex/hooks.json`.
    public static var standard: URL {
        if let dir = ProcessInfo.processInfo.environment["CODEX_HOME"], !dir.isEmpty { return URL(fileURLWithPath: dir).appendingPathComponent("hooks.json") }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json")
    }

    public static var script: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CatNotch/codex-hook")
    }

    /// Server down or any error: no output and exit 0, which leaves the call to Codex's own prompt.
    static func scriptText(port: Int, token: String) -> String {
        "#!/bin/sh\n# Written by CatNotch: hands Codex's approvals and events to the Notch.\n"
            + "curl -sf -m 64 -X POST -H 'Authorization: Bearer \(token)' -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:\(port)/desknotch/codex || true\n"
    }

    static func command(_ script: URL) -> String { "'\(script.path)'" }

    /// Only `PermissionRequest` waits for a click; the rest report and get an empty reply at once.
    static let events = [("PermissionRequest", timeout), ("PreToolUse", 5), ("PostToolUse", 5), ("UserPromptSubmit", 5), ("Stop", 5), ("Interrupt", 5), ("SessionEnd", 5)]

    /// Installs or removes our entries and script. Every other entry stays. True when `hooks.json` changed.
    @discardableResult
    static func edit(_ file: URL, script: URL, add: Bool, port: Int, token: String) throws -> Bool {
        var text = ""
        if let data = try? Data(contentsOf: file) { text = String(decoding: data, as: UTF8.self) } else if !add { try? FileManager.default.removeItem(at: script); return false }
        var root: [String: Any] = [:]
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { throw ClaudeSettingsFile.Failure.invalid }
            root = object
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        let ours = command(script)
        let isOurs = { (hook: Any) in (hook as? [String: Any])?["command"] as? String == ours }
        for (event, timeout) in Self.events {
            var kept: [Any] = []
            for item in hooks[event] as? [Any] ?? [] {
                guard var group = item as? [String: Any], let inside = group["hooks"] as? [Any], inside.contains(where: isOurs) else { kept.append(item); continue }
                let rest = inside.filter { !isOurs($0) }
                if !rest.isEmpty { group["hooks"] = rest; kept.append(group) }
            }
            if add { kept.append(["hooks": [["type": "command", "command": ours, "timeout": timeout]]]) }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        do {
            if add {
                try FileManager.default.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(scriptText(port: port, token: token).utf8).write(to: script, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path) // the token is in it
            } else {
                try? FileManager.default.removeItem(at: script)
            }
            var out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            out.append(10)
            if out == Data(text.utf8) { return false }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try out.write(to: file, options: .atomic)
            return true
        } catch {
            throw ClaudeSettingsFile.Failure.write
        }
    }
}
