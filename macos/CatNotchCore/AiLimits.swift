import Foundation

/// One plan window of an AI tool, as its provider reports it.
public struct Limit: Codable, Equatable, Sendable {
    /// SESSION, WEEK or MONTH: a window named by its length, so every provider reads the same way.
    public var label: String
    /// Percent of the limit used, 0 to 100.
    public var used: Double
    public var resetsAt: Date?
    /// The model group a window belongs to ("Gemini", "Claude·GPT"), for a tool with several; nil for one.
    public var group: String?

    public init(label: String, used: Double, resetsAt: Date?, group: String? = nil) {
        self.label = label; self.used = used; self.resetsAt = resetsAt; self.group = group
    }

    /// The window's length, short enough to sit under an orb.
    public var short: String { ["SESSION": "5H", "WEEK": "7D", "MONTH": "30D"][label] ?? label }
    /// The warning colour starts here, judged on the number the orb shows.
    public var isNearlyOut: Bool { used.rounded() >= 80 }
}

public extension Array where Element == Limit {
    /// Whether `limit` is the first (shortest) window of its group: the one that stops you first, so it takes the
    /// accent even when it is a week or a month (a plan with no 5 hour window).
    func leads(_ limit: Limit) -> Bool { first { $0.group == limit.group }?.label == limit.label }
}

public enum LimitsError: String, Codable, Sendable {
    /// The provider turned the login down: the tool needs signing in again.
    case expired
    /// Unreachable, rate limited, or an answer we cannot read.
    case unavailable
}

public enum Reading: Equatable, Sendable {
    case limits([Limit])
    case failed(LimitsError)
}

public struct ProviderLimits: Equatable, Sendable, Identifiable {
    public var name: String
    public var reading: Reading
    /// When the reading was taken (used to mark stale readings after 2 minutes).
    public var at: Date?
    /// Set only when the reading is a saved one that could not be checked now (Antigravity closed): when it was taken.
    public var asOf: Date?
    public var id: String { name }

    public init(name: String, reading: Reading, at: Date? = nil, asOf: Date? = nil) {
        self.name = name; self.reading = reading; self.at = at; self.asOf = asOf
    }

    /// "as of 2h ago" for a saved reading, nil for a fresh one.
    public func asOfText(now: Date) -> String? {
        guard let asOf else { return nil }
        return now.timeIntervalSince(asOf) < 60 ? "as of just now" : "as of \(ResetText.short(now, now: asOf)) ago" // the time since, read like a reset
    }

    /// Note for a stale window: "updating…" once `resetsAt` has passed, or "updated Xm ago" when older than 2 minutes.
    public func note(for limit: Limit, now: Date) -> String? {
        if let resetsAt = limit.resetsAt, resetsAt <= now { return "updating…" }
        if let at, now.timeIntervalSince(at) > 120 { return "updated \(ResetText.short(now, now: at)) ago" }
        return nil
    }

    /// Card-level note (for RingsCard / overlay): prioritizes "updating…" if any window passed reset, then `asOfText`, then stale age.
    public func cardNote(now: Date, includeStaleAge: Bool) -> String? {
        if case .limits(let limits) = reading, limits.contains(where: { ($0.resetsAt ?? .distantFuture) <= now }) {
            return "updating…"
        }
        if let asOfText = asOfText(now: now) { return asOfText }
        guard includeStaleAge, let at, now.timeIntervalSince(at) > 120 else { return nil }
        return "updated \(ResetText.short(now, now: at)) ago"
    }
}

public extension Array where Element == ProviderLimits {
    /// Earliest future `resetsAt` across all limits, so polling can wake right when a window resets.
    func nextReset(after now: Date) -> Date? {
        flatMap { p -> [Limit] in
            if case .limits(let limits) = p.reading { return limits }
            return []
        }
        .compactMap(\.resetsAt)
        .filter { $0 > now }
        .min()
    }

    /// How long `poll()` should sleep: 30s or until the earliest `resetsAt` (at least 1s).
    func pollInterval(now: Date) -> TimeInterval {
        let resetWait = nextReset(after: now).map { Swift.max(1, $0.timeIntervalSince(now) + 0.5) } ?? 30
        return Swift.min(30, resetWait)
    }
}

/// The sign-in a tool keeps on disk. It only ever goes to that tool's own provider.
public struct Credentials: Equatable, Sendable {
    public var token: String
    public var accountId: String?
    /// Antigravity only: the loopback port its language server answers on.
    public var port: Int?

    public init(token: String, accountId: String? = nil, port: Int? = nil) { self.token = token; self.accountId = accountId; self.port = port }

    private static func object(_ data: Data, _ key: String) -> [String: Any]? {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?[key] as? [String: Any]
    }

    /// Claude Code's login (Keychain item or `.credentials.json`): `{"claudeAiOauth": {"accessToken": …}}`.
    public static func claude(from data: Data) -> Credentials? {
        (object(data, "claudeAiOauth")?["accessToken"] as? String).flatMap { $0.isEmpty ? nil : Credentials(token: $0) }
    }

    /// Codex's `auth.json`: `{"tokens": {"access_token": …, "account_id": …}}`.
    public static func codex(from data: Data) -> Credentials? {
        guard let tokens = object(data, "tokens"), let token = tokens["access_token"] as? String, !token.isEmpty else { return nil }
        return Credentials(token: token, accountId: tokens["account_id"] as? String)
    }

    /// Antigravity's servers in `ps -E -ww -ax -o pid=,command=` output: pid and CSRF token, from `--csrf_token`
    /// (before 2.37) or the `ANTIGRAVITY_SERVER_CSRF_TOKEN` env var `-E` appends (2.37 on). The app runs `language_server`,
    /// the IDE `~/.gemini/bin/agy --hub`; both answer the same quota for the one account.
    public static func antigravityServers(inProcessList list: String) -> [(pid: Int32, token: String)] {
        list.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ").map(String.init)
            guard words.contains(where: { $0.hasSuffix("/language_server") || $0.contains("/language_server_macos") || $0.hasSuffix("/agy") }),
                  value("--app_data_dir", in: words)?.hasPrefix("antigravity") == true,
                  let token = value("--csrf_token", in: words) ?? value("ANTIGRAVITY_SERVER_CSRF_TOKEN", in: words),
                  !token.isEmpty,
                  let pid = words.first.flatMap({ Int32($0) }) else { return nil }
            return (pid, token)
        }
    }

    /// The TCP ports in `lsof -nP -iTCP -sTCP:LISTEN` output ("… 127.0.0.1:53421 (LISTEN)").
    public static func listeningPorts(inLsof output: String) -> [Int] {
        var ports: [Int] = []
        for line in output.split(separator: "\n") where line.hasSuffix("(LISTEN)") {
            let address = line.split(separator: " ").dropLast().last ?? ""
            if let port = address.split(separator: ":").last.flatMap({ Int($0) }), !ports.contains(port) { ports.append(port) }
        }
        return ports
    }

    /// `--flag value` or `--flag=value` (so also an env var `NAME=value`).
    private static func value(_ flag: String, in words: [String]) -> String? {
        if let i = words.firstIndex(of: flag), i + 1 < words.count { return words[i + 1] }
        return words.first { $0.hasPrefix(flag + "=") }.map { String($0.dropFirst(flag.count + 1)) }
    }
}

/// The tools whose limits are shown, each with its endpoint and its answer's shape.
public enum LimitsProvider: String, CaseIterable, Sendable {
    case claude = "Claude", codex = "Codex", antigravity = "Antigravity"

    public var name: String { rawValue }

    /// Antigravity's language server method, on its loopback port.
    public static func antigravityURL(port: Int, method: String) -> URL {
        URL(string: "https://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/\(method)")!
    }

    /// A Connect call to Antigravity's own language server; the CSRF token never leaves the Mac.
    public static func antigravityRequest(port: Int, token: String, method: String) -> URLRequest {
        var request = URLRequest(url: antigravityURL(port: port, method: method))
        request.httpMethod = "POST"
        request.timeoutInterval = 5
        request.setValue(token, forHTTPHeaderField: "X-Codeium-Csrf-Token")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"metadata":{"ideName":"antigravity","extensionName":"antigravity","locale":"en","ideVersion":"unknown"}}"#.utf8)
        return request
    }

    public func request(_ credentials: Credentials) -> URLRequest {
        if self == .antigravity {
            return Self.antigravityRequest(port: credentials.port ?? 0, token: credentials.token, method: "RetrieveUserQuotaSummary")
        }
        var request = URLRequest(url: URL(string: self == .claude ? "https://api.anthropic.com/api/oauth/usage" : "https://chatgpt.com/backend-api/wham/usage")!)
        request.timeoutInterval = 15
        request.setValue("Bearer \(credentials.token)", forHTTPHeaderField: "Authorization")
        switch self {
        case .antigravity: break
        case .claude:
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        case .codex:
            request.setValue("codex_cli_rs", forHTTPHeaderField: "User-Agent")
            if let id = credentials.accountId { request.setValue(id, forHTTPHeaderField: "chatgpt-account-id") }
        }
        return request
    }

    /// The limits in a provider's answer, or nil when it holds none we can read.
    public func parse(_ data: Data) -> [Limit]? {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func percent(_ value: Any?) -> Double { min(100, max(0, (value as? NSNumber)?.doubleValue ?? 0)) }
        let limits: [Limit]
        switch self {
        case .claude:
            limits = [("five_hour", "SESSION"), ("seven_day", "WEEK")].compactMap { key, label in
                guard let window = body[key] as? [String: Any] else { return nil }
                return Limit(label: label, used: percent(window["utilization"]), resetsAt: (window["resets_at"] as? String).flatMap(Self.date))
            }
        case .codex:
            // Plans differ: Go has one 30 day window, Plus and Pro a 5 hour and a weekly one.
            let rate = body["rate_limit"] as? [String: Any]
            limits = ["primary_window", "secondary_window"].compactMap { key in
                guard let window = rate?[key] as? [String: Any] else { return nil }
                let seconds = (window["limit_window_seconds"] as? NSNumber)?.doubleValue ?? 0
                return Limit(label: Self.codexWindowLabel(seconds: seconds),
                             used: percent(window["used_percent"]),
                             resetsAt: (window["reset_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
            }
        case .antigravity:
            limits = Self.antigravityLimits(body)
        }
        return limits.isEmpty ? nil : limits
    }

    private static func codexWindowLabel(seconds: Double) -> String {
        seconds <= 86_400 ? "SESSION" : seconds <= 7 * 86_400 ? "WEEK" : "MONTH"
    }

    /// Reads the tail (last 64 KB) of a Codex session JSONL file and parses its newest `rate_limits`.
    public static func codexSession(atPath path: String) -> (limits: [Limit], at: Date?)? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let offset = size > 65_536 ? size - 65_536 : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        return codexSession(from: data)
    }

    /// Parses the newest `token_count` `rate_limits` event from a Codex session JSONL tail.
    public static func codexSession(from data: Data) -> (limits: [Limit], at: Date?)? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).reversed() {
            guard line.contains("rate_limits"),
                  let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  obj["type"] as? String == "event_msg",
                  let payload = obj["payload"] as? [String: Any],
                  payload["type"] as? String == "token_count",
                  let rate = payload["rate_limits"] as? [String: Any] else { continue }
            let limits = ["primary", "secondary"].compactMap { key -> Limit? in
                guard let w = rate[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
                let minutes = (w["window_minutes"] as? NSNumber)?.doubleValue
                    ?? ((w["limit_window_seconds"] as? NSNumber)?.doubleValue ?? 0) / 60
                let reset = (w["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                    ?? (w["resets_at"] as? String).flatMap(date)
                return Limit(label: codexWindowLabel(seconds: minutes * 60), used: min(100, max(0, used)), resetsAt: reset)
            }
            guard !limits.isEmpty else { continue }
            return (limits, (obj["timestamp"] as? String).flatMap(date))
        }
        return nil
    }

    /// `{response?: {groups: [{displayName, buckets: [{bucketId, window?, remainingFraction | remaining.remainingFraction, resetTime}]}]}}`.
    /// Gemini first, then Claude·GPT, each 5h then week. Undocumented, so both places the fraction has been seen are read.
    private static func antigravityLimits(_ body: [String: Any]) -> [Limit] {
        let groups = ((body["response"] as? [String: Any]) ?? body)["groups"] as? [[String: Any]] ?? []
        return groups.flatMap { group -> [Limit] in
            let title = (group["displayName"] as? String ?? "").lowercased()
            let name = title.contains("gemini") ? "Gemini" : title.contains("claude") || title.contains("gpt") ? "Claude·GPT" : group["displayName"] as? String ?? "?"
            let windows = (group["buckets"] as? [[String: Any]] ?? []).compactMap { bucket -> Limit? in
                guard bucket["disabled"] as? Bool != true else { return nil }
                let key = [bucket["window"], bucket["bucketId"], bucket["displayName"]].compactMap { $0 as? String }.joined(separator: " ").lowercased()
                let label = key.contains("week") ? "WEEK" : ["5h", "5-h", "five", "session"].contains(where: key.contains) ? "SESSION" : nil
                guard let label else { return nil }
                // Proto JSON leaves a zero out, so a bucket with no fraction has none left.
                let left = (bucket["remainingFraction"] ?? (bucket["remaining"] as? [String: Any])?["remainingFraction"]) as? NSNumber
                let reset: Date? = (bucket["resetTime"] as? String).flatMap(date)
                    ?? (bucket["resetTime"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                return Limit(label: label, used: min(100, max(0, 100 - (left?.doubleValue ?? 0) * 100)), resetsAt: reset, group: name)
            }
            return windows.sorted { $0.label == "SESSION" && $1.label != "SESSION" }
        }
    }

    /// ISO 8601 with or without fractional seconds ("2025-11-05T12:00:00.123456+00:00").
    static func date(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// When a limit refills, in the words the orb uses.
public enum ResetText {
    /// "14m", "2h 14m", "26d 1h". Already past is "0m".
    public static func full(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded()))
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        return hours < 24 ? "\(hours)h \(minutes % 60)m" : "\(hours / 24)d \(hours % 24)h"
    }

    /// Just the leading unit: "14m", "2h", "26d".
    public static func short(_ date: Date, now: Date) -> String { String(full(date, now: now).split(separator: " ")[0]) }
}

extension StoreData {
    /// Whether the AI usage view is on. Unset is on; asking for the login happens when the view is first opened.
    public var showAiUsage: Bool {
        get { if case .bool(let on)? = settings["showAiUsage"] { on } else { true } }
        set { settings["showAiUsage"] = .bool(newValue) }
    }

    /// Whether one tool's card is on Home (settings key `showAiUsage.Claude` / `.Codex`). Unset is on.
    public func showsUsage(_ provider: LimitsProvider) -> Bool {
        if case .bool(let on)? = settings["showAiUsage.\(provider.rawValue)"] { on } else { true }
    }

    public mutating func setShowsUsage(_ provider: LimitsProvider, _ on: Bool) {
        settings["showAiUsage.\(provider.rawValue)"] = .bool(on)
    }

    /// How every tool's usage card draws its windows: activity rings (unset) or the Electron Notch's orbs.
    public var usageRings: Bool {
        get { if case .string(let style)? = settings["usageStyle"] { style != "orbs" } else { true } }
        set { settings["usageStyle"] = .string(newValue ? "rings" : "orbs") }
    }

    /// The tools whose cards are switched on.
    public var usageProviders: [LimitsProvider] { LimitsProvider.allCases.filter(showsUsage) }

    /// The answer to "may CatNotch read the Claude Code and Codex logins?": nil is not asked yet.
    public var aiConsent: Bool? {
        get { if case .bool(let yes)? = settings["aiConsent"] { yes } else { nil } }
        set { settings["aiConsent"] = newValue.map(JSONValue.bool) }
    }
}

/// Reads every provider's limits and remembers the last good reading of each.
///
/// - A failed check shows the last good reading instead (an expired login does not: see spec 0025).
/// - Checks closer than 15 s reuse it outright, and a provider that answered "unavailable" is left alone for five
///   minutes: the endpoints rate limit, and Claude Code polls the same one.
/// - Readings are also kept in `cache`, so a relaunch shows numbers while the endpoint is rate limiting.
public actor LimitsReader {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    static let minGap: TimeInterval = 15
    static let backoffSteps: [TimeInterval] = [30, 60, 120, 300]

    private struct Entry: Codable { var at: Date; var limits: [Limit] }

    private let credentials: @Sendable (LimitsProvider) async -> Credentials?
    private let send: Send
    private let now: @Sendable () -> Date
    private let cache: URL?
    private var lastGood: [String: Entry]
    private var blockedUntil: [String: Date] = [:]
    private var failures: [String: Int] = [:]

    /// `credentials` is nil for a tool that is not signed in; `send` returns the body and the HTTP status.
    public init(cache: URL?, credentials: @escaping @Sendable (LimitsProvider) async -> Credentials?, send: @escaping Send, now: @escaping @Sendable () -> Date = { Date() }) {
        self.cache = cache
        self.credentials = credentials
        self.send = send
        self.now = now
        lastGood = cache.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// The readings of `providers` that are signed in; a tool left out is not read at all. `force` (a retry) skips the back-off.
    public func read(_ providers: [LimitsProvider] = LimitsProvider.allCases, force: Bool = false) async -> [ProviderLimits] {
        var results = [ProviderLimits?](repeating: nil, count: providers.count)
        await withTaskGroup(of: (Int, ProviderLimits?).self) { group in
            for (i, provider) in providers.enumerated() { group.addTask { (i, await self.read(provider, force: force)) } }
            for await (i, reading) in group { results[i] = reading }
        }
        return results.compactMap { $0 }
    }

    /// Records a passive local reading (such as Codex session `rate_limits`) if it is newer than the saved one.
    public func record(_ provider: LimitsProvider, limits: [Limit], at: Date? = nil) -> ProviderLimits {
        let name = provider.name
        let takenAt = at ?? now()
        if let existing = lastGood[name], existing.at >= takenAt {
            return ProviderLimits(name: name, reading: .limits(existing.limits), at: existing.at)
        }
        storeSuccess(name, limits: limits, at: takenAt)
        return ProviderLimits(name: name, reading: .limits(limits), at: takenAt)
    }

    private func storeSuccess(_ name: String, limits: [Limit], at takenAt: Date) {
        lastGood[name] = Entry(at: takenAt, limits: limits)
        blockedUntil[name] = nil
        failures[name] = nil
        save()
    }

    private func read(_ provider: LimitsProvider, force: Bool) async -> ProviderLimits? {
        let name = provider.name
        let previous = lastGood[name].map { Reading.limits($0.limits) }
        func card(_ reading: Reading?, at: Date? = nil) -> ProviderLimits? { reading.map { ProviderLimits(name: name, reading: $0, at: at) } }
        let current = now()
        if !force, let entry = lastGood[name], current.timeIntervalSince(entry.at) < Self.minGap,
           !entry.limits.contains(where: { ($0.resetsAt ?? .distantFuture) <= current }) {
            return card(previous, at: entry.at)
        }
        if !force, let until = blockedUntil[name], until > current { return card(previous ?? .failed(.unavailable), at: lastGood[name]?.at) }
        guard let credentials = await credentials(provider) else {
            // Not signed in: no card. Antigravity closed is not signed out: its saved reading stays, with its age, until it opens.
            guard provider == .antigravity, let entry = lastGood[name] else { return nil }
            return ProviderLimits(name: name, reading: .limits(entry.limits), at: entry.at, asOf: entry.at)
        }

        guard let reading = await fetch(provider, credentials) else {
            return card(previous, at: lastGood[name]?.at)
        }
        switch reading {
        case .limits(let limits):
            let takenAt = now()
            storeSuccess(name, limits: limits, at: takenAt)
            #if DEBUG
            let summary = limits.map { "\($0.label):\(Int($0.used.rounded()))%" }.joined(separator: " ")
            print("[AiLimits] \(name) fresh \(summary) at \(takenAt)")
            #endif
            return card(reading, at: takenAt)
        case .failed(.unavailable):
            let count = failures[name, default: 0]
            failures[name] = count + 1
            let delay = Self.backoffSteps[min(count, Self.backoffSteps.count - 1)]
            blockedUntil[name] = now().addingTimeInterval(delay)
            return card(previous ?? reading, at: lastGood[name]?.at)
        case .failed(.expired):
            return card(reading)
        }
    }

    private func fetch(_ provider: LimitsProvider, _ credentials: Credentials) async -> Reading? {
        do {
            let (data, status) = try await send(provider.request(credentials))
            if status == 401 || status == 403 { return .failed(.expired) }
            guard (200..<300).contains(status), let limits = provider.parse(data) else { return .failed(.unavailable) }
            return .limits(limits)
        } catch is CancellationError {
            return nil
        } catch let error as URLError where error.code == .cancelled {
            return nil
        } catch {
            return .failed(.unavailable)
        }
    }

    private func save() {
        guard let cache, let data = try? JSONEncoder().encode(lastGood) else { return }
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache, options: .atomic)
    }
}
