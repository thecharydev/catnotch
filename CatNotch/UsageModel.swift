import Foundation
import Observation
import CatNotchCore

/// The AI usage limits for every display's Notch. One reader and one answer, shared; the logins are only read after the
/// user has said yes (see `consented`), and only while the AI usage view is showing.
@MainActor @Observable
final class UsageModel {
    /// Nil until the first reading; empty when no switched-on tool is signed in.
    private var readings: [ProviderLimits]?
    /// The readings of the tools switched on in Settings, so turning one off hides its card at once.
    var providers: [ProviderLimits]? { readings?.filter { p in data.usageProviders.contains { $0.name == p.name } } }
    private var data: StoreData
    private let store: CatNotchStore
    private let reader: LimitsReader
    private(set) var refreshing = false
    private var pendingForcedRefresh = false
    private var homeOpen = false

    init(store: CatNotchStore) {
        self.store = store
        data = store.data
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        reader = LimitsReader(cache: support.appending(path: "CatNotch/limits-cache.json"), credentials: Self.credentials, send: { request in
            let (body, response) = try await Self.session.data(for: request)
            return (body, (response as? HTTPURLResponse)?.statusCode ?? 0)
        })
        // Lives as long as the app.
        _ = store.observe { [weak self] next in MainActor.assumeIsolated { self?.data = next } }
    }

    /// Whether the AI usage view is on (Settings, or a "Not now" to the question, turns it off). With both tools
    /// switched off there is nothing to show, so it is off too.
    var available: Bool { data.showAiUsage && !data.usageProviders.isEmpty }

    /// "Claude or Codex", for the "no sign-in" card.
    var enabledNames: String { data.usageProviders.map(\.name).joined(separator: " or ") }

    /// The master switch alone (Settings shows the provider toggles while it is on).
    var masterOn: Bool { data.showAiUsage }

    func shows(_ provider: LimitsProvider) -> Bool { data.showsUsage(provider) }

    /// Rings or orbs, for every tool's card.
    var rings: Bool {
        get { data.usageRings }
        set { store.update { $0.usageRings = newValue } }
    }

    /// Switching a tool back on reads it now rather than at the next 30 s poll.
    func setShows(_ provider: LimitsProvider, _ on: Bool) {
        store.update { $0.setShowsUsage(provider, on) }
        if on { Task { await refresh() } }
    }

    /// Switching it back on after "Not now" asks the question again.
    func setAvailable(_ on: Bool) {
        store.update {
            $0.showAiUsage = on
            if on && $0.aiConsent == false { $0.aiConsent = nil }
        }
    }

    /// Checks now and every 30 s (waking early when the earliest `resetsAt` passes) for as long as Home is open.
    func poll() async {
        homeOpen = true
        defer { homeOpen = false }
        while !Task.isCancelled {
            // Let an already-started refresh finish saving its Reading even if the Notch closes mid-flight.
            let inFlight = Task { await refresh() }
            await inFlight.value
            let wait = readings?.pollInterval(now: Date()) ?? 30
            try? await Task.sleep(for: .seconds(wait))
        }
    }

    /// `force` (a reload) skips the reader's gap and back-off; if a check is in flight, one forced refresh runs right after.
    func refresh(force: Bool = false) async {
        guard available, data.aiConsent == true else { return }
        if refreshing {
            if force { pendingForcedRefresh = true }
            return
        }
        refreshing = true
        readings = await reader.read(data.usageProviders, force: force)
        refreshing = false
        if pendingForcedRefresh {
            pendingForcedRefresh = false
            await refresh(force: true)
        }
    }

    /// Called when an AI turn ends (`Stop` hook). Reads local Codex `rate_limits` at zero network cost, and refreshes
    /// that single provider if Home is currently open.
    func handleTurnEnd(_ provider: LimitsProvider, transcriptPath: String?) {
        guard available, data.aiConsent == true, data.showsUsage(provider) else { return }
        Task {
            if provider == .codex, let transcriptPath,
               let parsed = await Task.detached(operation: { LimitsProvider.codexSession(atPath: transcriptPath) }).value {
                let updated = await reader.record(.codex, limits: parsed.limits, at: parsed.at)
                merge(updated)
            }
            guard homeOpen, !refreshing else { return }
            refreshing = true
            defer { refreshing = false }
            if let updated = await reader.read([provider]).first {
                merge(updated)
            }
        }
    }

    private func merge(_ updated: ProviderLimits) {
        var next = readings ?? []
        if let i = next.firstIndex(where: { $0.name == updated.name }) { next[i] = updated }
        else { next.append(updated) }
        readings = next
    }

    /// True until the user has answered the question on the view; nothing is read before then.
    var needsConsent: Bool { data.aiConsent == nil }

    /// The answer to the card on the view. "Not now" turns AI usage off; switching it on in Settings asks again.
    func answer(_ allowed: Bool) {
        store.update {
            $0.aiConsent = allowed
            if !allowed { $0.showAiUsage = false }
        }
        if allowed { Task { await refresh() } }
    }

    /// Each tool's login as it keeps it: Claude Code in the Keychain (macOS shows its own prompt the first time) or in
    /// `~/.claude/.credentials.json`, Codex in `~/.codex/auth.json`. Nil means not signed in.
    nonisolated private static func credentials(_ provider: LimitsProvider) async -> Credentials? {
        func file(_ path: String) -> Data? { try? Data(contentsOf: FileManager.default.homeDirectoryForCurrentUser.appending(path: path)) }
        switch provider {
        case .claude:
            let secret = await SystemModel.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"])
            return Credentials.claude(from: Data(secret.utf8)) ?? file(".claude/.credentials.json").flatMap(Credentials.claude)
        case .codex:
            return file(".codex/auth.json").flatMap(Credentials.codex)
        case .antigravity:
            return await antigravity()
        }
    }

    private actor AntigravityCache {
        var cached: Credentials?
        func get() -> Credentials? { cached }
        func set(_ value: Credentials?) { cached = value }
    }
    private static let antigravityCache = AntigravityCache()

    /// A running Antigravity server (the app's or the IDE's): probes the cached port first, falling back to `ps` + `lsof`.
    nonisolated private static func antigravity() async -> Credentials? {
        func probe(_ creds: Credentials) async -> Bool {
            guard let port = creds.port else { return false }
            let req = LimitsProvider.antigravityRequest(port: port, token: creds.token, method: "RetrieveUserQuotaSummary")
            guard let (body, response) = try? await session.data(for: req),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  LimitsProvider.antigravity.parse(body) != nil else { return false }
            return true
        }
        if let cached = await antigravityCache.get(), await probe(cached) { return cached }
        let list = await SystemModel.run("/bin/ps", ["-E", "-ww", "-ax", "-o", "pid=,command="])
        for server in Credentials.antigravityServers(inProcessList: list) {
            let lsof = await SystemModel.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-a", "-p", "\(server.pid)"])
            for port in Credentials.listeningPorts(inLsof: lsof) {
                let creds = Credentials(token: server.token, port: port)
                if await probe(creds) {
                    await antigravityCache.set(creds)
                    return creds
                }
            }
        }
        await antigravityCache.set(nil)
        return nil
    }

    /// Default TLS everywhere, except that Antigravity's language server on 127.0.0.1 signs its own certificate.
    nonisolated private static let session = URLSession(configuration: .ephemeral, delegate: LoopbackTrust(), delegateQueue: nil)
}

private final class LoopbackTrust: NSObject, URLSessionDelegate, Sendable {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == "127.0.0.1", let trust = space.serverTrust
        else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}
