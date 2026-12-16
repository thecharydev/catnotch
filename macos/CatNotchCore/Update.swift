import CryptoKit
import Foundation

public struct ReleaseFile: Equatable, Sendable {
    public let url: String
    /// Base64 sha512, as in `latest-mac.yml`.
    public let sha512: String
    /// Byte size from `latest-mac.yml`, used when the download response omits Content-Length.
    public let size: Int64?

    public init(url: String, sha512: String, size: Int64? = nil) {
        self.url = url
        self.sha512 = sha512
        self.size = size
    }
}

public enum UpdateError: Error, Equatable, Sendable {
    /// The feed has no version or no zip.
    case feed
    /// The download does not match its checksum.
    case checksum
    /// The app's folder is read-only, as on a disk image.
    case unwritable
    case failed
}

/// How urgent a Release on offer is.
public enum UpdateLevel: Equatable, Sendable {
    case critical, bugFix, info

    public var label: String {
        switch self {
        case .critical: "Critical"
        case .bugFix: "Bug fix"
        case .info: "Info"
        }
    }
}

/// What Settings shows for the Update button.
public enum UpdateState: Equatable, Sendable {
    case idle, checking, upToDate
    /// The check itself failed (offline, bad feed); nothing was installed.
    case checkFailed
    case available(version: String)
    case downloading(percent: Int?)
    case installing
    /// The new app is already in place; the old one runs until the user restarts.
    case installed(version: String)
    case unwritable
    case failed
}

/// A Release's `latest-mac.yml`: the version and the zip to install.
public enum UpdateFeed {

    /// ponytail: reads only the `version`, `url` and `sha512` lines electron-builder writes, not YAML in general.
    public static func parse(_ text: String) throws -> (version: String, zip: ReleaseFile) {
        var version: String?
        var files: [ReleaseFile] = []
        var url: String?
        var sha512: String?
        var size: Int64?
        func flush() {
            if let u = url, let s = sha512 { files.append(ReleaseFile(url: u, sha512: s, size: size)) }
            (url, sha512, size) = (nil, nil, nil)
        }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("version:") { flush(); version = value(line, "version:") }
            else if line.hasPrefix("- url:") { flush(); url = value(line, "- url:") }
            else if raw.hasPrefix(" "), line.hasPrefix("sha512:") { sha512 = value(line, "sha512:") }
            else if raw.hasPrefix(" "), line.hasPrefix("size:") { size = Int64(value(line, "size:")) }
            else if !raw.hasPrefix(" ") { flush() }
        }
        flush()
        let zip = files.first { $0.url.hasSuffix("-arm64-mac.zip") } ?? files.first { $0.url.hasSuffix("-universal-mac.zip") }
        guard let version, !version.isEmpty, let zip else { throw UpdateError.feed }
        return (version, zip)
    }

    private static func value(_ line: String, _ key: String) -> String {
        String(line.dropFirst(key.count)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
    }

    /// Whether `a` is a later version than `b`, number by number.
    public static func isNewer(_ a: String, than b: String) -> Bool {
        let (x, y) = (a.split(separator: ".").map { Int($0) ?? 0 }, b.split(separator: ".").map { Int($0) ?? 0 })
        for i in 0..<max(x.count, y.count) {
            let (l, r) = (i < x.count ? x[i] : 0, i < y.count ? y[i] : 0)
            if l != r { return l > r }
        }
        return false
    }
}

extension StoreData {
    /// When the app last looked for a new version by itself (`lastUpdateCheck`, seconds since 1970).
    public var lastUpdateCheck: Date? {
        get { if case .number(let at)? = settings["lastUpdateCheck"] { Date(timeIntervalSince1970: at) } else { nil } }
        set { settings["lastUpdateCheck"] = newValue.map { .number($0.timeIntervalSince1970) } ?? .null }
    }

    /// The newest version whose "What's new" the user has been shown (`seenVersion`).
    public var seenVersion: String? {
        get { if case .string(let version)? = settings["seenVersion"] { version } else { nil } }
        set { settings["seenVersion"] = newValue.map(JSONValue.string) ?? .null }
    }
}

/// How often the app looks for a new version by itself (`updateFrequency`).
public enum UpdateFrequency: String, CaseIterable, Sendable {
    case hourly, daily, weekly, monthly, never

    /// Unset or unknown means daily, as before the setting existed.
    public init(setting: String?) { self = setting.flatMap(UpdateFrequency.init(rawValue:)) ?? .daily }

    public var label: String { self == .never ? "Never" : rawValue.capitalized }

    /// Seconds between automatic checks; nil for never.
    public var interval: TimeInterval? {
        switch self {
        case .hourly: 3600
        case .daily: 24 * 3600
        case .weekly: 7 * 24 * 3600
        case .monthly: 30 * 24 * 3600
        case .never: nil
        }
    }
}

extension StoreData {
    public var updateFrequency: UpdateFrequency {
        get { if case .string(let raw)? = settings["updateFrequency"] { UpdateFrequency(setting: raw) } else { .daily } }
        set { settings["updateFrequency"] = .string(newValue.rawValue) }
    }
}

/// When the app looks for a new version by itself.
public enum UpdateSchedule {
    /// True when nothing was checked yet or the last check is older than the frequency. A last check in the
    /// future (the clock was set back) counts as due, so the app does not wait for the clock to catch up.
    /// Never is never due.
    public static func isDue(lastCheck: Date?, now: Date, frequency: UpdateFrequency = .daily) -> Bool {
        guard let interval = frequency.interval else { return false }
        guard let lastCheck else { return true }
        let age = now.timeIntervalSince(lastCheck)
        return age < 0 || age >= interval
    }

    /// Human-readable "Last checked: ..." label for Settings.
    public static func lastCheckedText(_ date: Date?, locale: Locale = .current, calendar: Calendar = .current) -> String {
        guard let date else { return "Last checked: Never" }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return "Last checked: \(formatter.string(from: date))"
    }
}

/// The short titles of what changed, taken from a GitHub Release body.
public enum ReleaseNotes {
    private static let skippedTypes: Set<String> = ["chore", "docs", "ci"]
    private static let skippedScopes: Set<String> = ["website"]

    private struct Bullet {
        let type: String?
        let isSkipped: Bool
        let title: String
    }

    /// Reads an optional `[critical]`, `[bug]`, or `[info]` marker from the release body,
    /// falling back to `.bugFix` when any shown bullet starts with `fix`/`hotfix` and `.info` otherwise.
    public static func level(from body: String) -> UpdateLevel {
        let lower = body.lowercased()
        if lower.contains("[critical]") { return .critical }
        if lower.contains("[bug]") { return .bugFix }
        if lower.contains("[info]") { return .info }
        let hasFix = bullets(from: body).contains { !$0.isSkipped && ($0.type == "fix" || $0.type == "hotfix") }
        return hasFix ? .bugFix : .info
    }

    /// One title per bullet: the `by @x in <url>` tail and a `type(scope)!:` prefix are dropped, `chore`, `docs`,
    /// `ci`, and `(website)`-scoped lines are skipped (nothing the app user would notice), and the first letter
    /// is capitalised.
    /// ponytail: made for GitHub's generated "What's Changed" list; a hand-written body only gives its bullets.
    public static func titles(from body: String) -> [String] {
        bullets(from: body).compactMap { bullet in
            guard !bullet.isSkipped, !bullet.title.isEmpty else { return nil }
            return bullet.title.prefix(1).uppercased() + bullet.title.dropFirst()
        }
    }

    private static func bullets(from body: String) -> [Bullet] {
        body.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("* ") || line.hasPrefix("- "), !line.hasPrefix("* @"), !line.hasPrefix("- @") else { return nil }
            var title = String(line.dropFirst(2))
            title = title.replacingOccurrences(of: #" by @\S+ in \S+$"#, with: "", options: .regularExpression)
            var type: String?
            var isSkipped = false
            if let match = title.range(of: #"^[a-z]+(\([^)]*\))?!?: "#, options: .regularExpression) {
                let parsed = parsePrefix(String(title[match]))
                type = parsed.type
                isSkipped = skippedTypes.contains(parsed.type) || (!parsed.scopes.isEmpty && parsed.scopes.allSatisfy(skippedScopes.contains))
                title.removeSubrange(match)
            }
            return Bullet(type: type, isSkipped: isSkipped, title: title.trimmingCharacters(in: .whitespaces))
        }
    }

    private static func parsePrefix(_ prefix: String) -> (type: String, scopes: [String]) {
        guard let open = prefix.firstIndex(of: "("), let close = prefix.firstIndex(of: ")"), open < close else {
            return (String(prefix.prefix(while: \.isLetter)), [])
        }
        let type = String(prefix[..<open])
        let scopes = prefix[prefix.index(after: open)..<close]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return (type, scopes)
    }
}

/// Whether the "What's new" page opens by itself after a restart.
public enum WhatsNew {
    /// Only when a version was seen before and the running one is newer. Nothing seen is a fresh install, which
    /// has no update to read about.
    public static func shouldShow(seen: String?, running: String) -> Bool {
        guard let seen else { return false }
        return UpdateFeed.isNewer(running, than: seen)
    }
}

/// Puts a downloaded release in place of the installed app.
public enum UpdateInstall {
    /// The base64 sha512 of a file, read in chunks.
    public static func sha512(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA512()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return Data(hash.finalize()).base64EncodedString()
    }

    /// Whether the app can replace itself in `dir`: false on a read-only disk image.
    public static func writable(_ dir: URL) -> Bool {
        FileManager.default.isWritableFile(atPath: dir.path)
    }

    /// Verifies `zip`, unpacks it beside `installed` (the same volume, so the move is a rename) and swaps it in.
    /// The old app stays if anything fails; nothing is left behind either way.
    public static func install(zip: URL, sha512 expected: String, installed: URL) throws {
        let parent = installed.deletingLastPathComponent()
        guard writable(parent) else { throw UpdateError.unwritable }
        guard try sha512(of: zip) == expected else { throw UpdateError.checksum }
        let work = parent.appendingPathComponent(".catnotch-update")
        let fm = FileManager.default
        try? fm.removeItem(at: work)
        defer { try? fm.removeItem(at: work) }
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            guard run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) else { throw UpdateError.failed }
        } catch { throw UpdateError.failed }
        try swap(next: work.appendingPathComponent(installed.lastPathComponent), installed: installed)
    }

    /// Puts `next` in place of `installed`, which may be running: macOS lets a bundle be renamed under a live
    /// process. The old app is set aside first and put back if the move fails.
    public static func swap(next: URL, installed: URL) throws {
        let fm = FileManager.default
        let parent = installed.deletingLastPathComponent()
        guard writable(parent) else { throw UpdateError.unwritable }
        guard fm.fileExists(atPath: next.path) else { throw UpdateError.failed }
        let old = parent.appendingPathComponent(".\(installed.lastPathComponent).old")
        // Unsigned build: macOS would block the first launch of a downloaded app.
        guard run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", next.path]) else { throw UpdateError.failed }
        try? fm.removeItem(at: old)
        do {
            try fm.moveItem(at: installed, to: old)
            do { try fm.moveItem(at: next, to: installed) } catch {
                try fm.moveItem(at: old, to: installed)
                throw error
            }
        } catch { throw UpdateError.failed }
        try? fm.removeItem(at: old)
    }

    private static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
