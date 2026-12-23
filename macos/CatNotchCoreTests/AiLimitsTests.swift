import Foundation
import Testing
@testable import CatNotchCore

// MARK: fixtures (shaped like the providers' answers)

private let claudeBody = Data(#"""
{"five_hour":{"utilization":42.5,"resets_at":"2025-11-05T12:00:00.123456+00:00"},
 "seven_day":{"utilization":120,"resets_at":"2025-11-10T00:00:00+00:00"},
 "seven_day_opus":null}
"""#.utf8)

private let codexPlusBody = Data(#"""
{"plan_type":"plus","rate_limit":{
 "primary_window":{"limit_window_seconds":18000,"used_percent":10,"reset_at":1762000000},
 "secondary_window":{"limit_window_seconds":604800,"used_percent":55.5,"reset_at":1762500000}}}
"""#.utf8)

private let codexGoBody = Data(#"""
{"rate_limit":{"primary_window":{"limit_window_seconds":2592000,"used_percent":7,"reset_at":1764000000},"secondary_window":null}}
"""#.utf8)

private let claudeLogin = Data(#"{"claudeAiOauth":{"accessToken":"sk-claude","refreshToken":"r"}}"#.utf8)
private let codexLogin = Data(#"{"tokens":{"access_token":"tok-codex","account_id":"acct-1"}}"#.utf8)

private func ok(_ body: Data) -> Result<(Data, Int), URLError> { .success((body, 200)) }
private func status(_ code: Int) -> Result<(Data, Int), URLError> { .success((Data(), code)) }

// MARK: parsing

@Suite(.tags(.unit, .aiAgents))
struct AiLimitsUnitTests {

@Test func claudeReadsSessionAndWeek() throws {
    let limits = try #require(LimitsProvider.claude.parse(claudeBody))
    #expect(limits.map(\.label) == ["SESSION", "WEEK"])
    #expect(limits[0].used == 42.5)
    #expect(limits[1].used == 100) // clamped
    // Six fractional digits and a +00:00 offset still make the right instant.
    #expect(abs(limits[0].resetsAt!.timeIntervalSince1970 - 1_762_344_000.123) < 0.01)
    #expect(limits[1].resetsAt == Date(timeIntervalSince1970: 1_762_732_800))
}

@Test func codexNamesWindowsByLength() throws {
    let plus = try #require(LimitsProvider.codex.parse(codexPlusBody))
    #expect(plus.map(\.label) == ["SESSION", "WEEK"])
    #expect(plus.map(\.used) == [10, 55.5])
    #expect(plus[0].resetsAt == Date(timeIntervalSince1970: 1_762_000_000))
    #expect(try #require(LimitsProvider.codex.parse(codexGoBody)).map(\.label) == ["MONTH"]) // one 30 day window
}

@Test(arguments: LimitsProvider.allCases, ["", "not json", "[]", "{}", #"{"rate_limit":{}}"#, #"{"five_hour":null}"#])
func answersWithNoLimitsAreUnreadable(provider: LimitsProvider, body: String) {
    #expect(provider.parse(Data(body.utf8)) == nil)
}

// Both places the fraction has been seen, a zero left out (proto JSON), a disabled bucket and a reset as epoch seconds.
private let antigravityBody = Data(#"""
{"response":{"groups":[
 {"displayName":"Claude and GPT models","buckets":[
  {"bucketId":"claude-weekly","remaining":{"remainingFraction":0.6},"resetTime":"2026-12-05T00:00:00Z"},
  {"bucketId":"claude-5h","resetTime":1765000000}]},
 {"displayName":"Gemini Models","buckets":[
  {"bucketId":"gemini-5h","window":"5h","remainingFraction":0.42},
  {"bucketId":"gemini-weekly","remainingFraction":0.79},
  {"bucketId":"gemini-flash","remainingFraction":1,"disabled":true}]}]}}
"""#.utf8)

@Test func antigravityReadsEachGroupAndWindow() throws {
    let limits = try #require(LimitsProvider.antigravity.parse(antigravityBody))
    #expect(limits.map { "\($0.group!) \($0.label)" } == ["Claude·GPT SESSION", "Claude·GPT WEEK", "Gemini SESSION", "Gemini WEEK"])
    #expect(limits.map { $0.used.rounded() } == [100, 40, 58, 21])
    #expect(limits[0].resetsAt == Date(timeIntervalSince1970: 1_765_000_000))
    #expect(limits[1].resetsAt == Date(timeIntervalSince1970: 1_796_428_800))
}

@Test func antigravityReadsARealAnswer() throws { // captured from Antigravity 2.28.2, an account with only Gemini
    let body = Data(#"""
    {"response":{"groups":[{"displayName":"Gemini Models","description":"Models within this group: Gemini 4 Hydrogen","buckets":[
     {"bucketId":"gemini-weekly","displayName":"Weekly Limit Remaining","window":"weekly","remainingFraction":1,"resetTime":"2026-12-09T07:45:38Z"},
     {"bucketId":"gemini-5h","displayName":"Five Hour Limit Remaining","window":"5h","remainingFraction":1,"resetTime":"2026-12-02T12:45:38Z"}]}],
     "description":"Within each group, models share a weekly limit and a 5-hour limit."}}
    """#.utf8)
    let limits = try #require(LimitsProvider.antigravity.parse(body))
    #expect(limits.map { "\($0.group!) \($0.label) \(Int($0.used))" } == ["Gemini SESSION 0", "Gemini WEEK 0"])
}

@Test func findsTheAntigravityAppServerAndItsPorts() {
    let ps = """
      12 /Applications/Antigravity IDE.app/Contents/Resources/app/extensions/antigravity/bin/language_server_macos_arm --app_data_dir antigravity-ide --csrf_token ide
      34 /Applications/Antigravity.app/Contents/Resources/bin/language_server --csrf_token abc-123 --app_data_dir antigravity --extension_server_port 5000
      56 /Applications/Antigravity.app/Contents/Resources/bin/language_server --app_data_dir antigravity
    """
    // Every server with a token; the one without is skipped.
    let servers = Credentials.antigravityServers(inProcessList: ps)
    #expect(servers.map(\.pid) == [12, 34] && servers.map(\.token) == ["ide", "abc-123"])
    // 2.37 on: the token is in the environment `ps -E` appends.
    let env = "  78 /Applications/Antigravity.app/Contents/Resources/bin/language_server --app_data_dir antigravity --read_host_bridge_token_from_stdin PATH=/usr/bin ANTIGRAVITY_SERVER_CSRF_TOKEN=2f2c-ee58"
    #expect(Credentials.antigravityServers(inProcessList: env).first?.token == "2f2c-ee58")
    // The IDE's hub, as it runs today.
    let hub = "  42429 /Users/me/.gemini/bin/agy --hub --hub-port=63675 --app_data_dir=antigravity PATH=/usr/bin ANTIGRAVITY_SERVER_CSRF_TOKEN=2b8b-hub"
    #expect(Credentials.antigravityServers(inProcessList: hub).first?.pid == 42429 && Credentials.antigravityServers(inProcessList: hub).first?.token == "2b8b-hub")
    #expect(Credentials.antigravityServers(inProcessList: "  1 /usr/bin/vim --app_data_dir antigravity --csrf_token x").isEmpty)
    #expect(Credentials.antigravityServers(inProcessList: "  2 /x/language_server --app_data_dir other --csrf_token x").isEmpty)
    let lsof = """
    COMMAND     PID USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
    language_ 34 me   12u  IPv4 0x1      0t0  TCP 127.0.0.1:53421 (LISTEN)
    language_ 34 me   13u  IPv6 0x2      0t0  TCP [::1]:53421 (LISTEN)
    language_ 34 me   14u  IPv4 0x3      0t0  TCP 127.0.0.1:53422 (LISTEN)
    """
    #expect(Credentials.listeningPorts(inLsof: lsof) == [53421, 53422])
}

@Test func antigravityAsksItsOwnServerOnLoopback() {
    let request = LimitsProvider.antigravity.request(Credentials(token: "csrf", port: 53421))
    #expect(request.url?.absoluteString == "https://127.0.0.1:53421/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "X-Codeium-Csrf-Token") == "csrf")
    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
}

@Test func limitShortNamesAndWarning() {
    #expect(["SESSION", "WEEK", "MONTH", "X"].map { Limit(label: $0, used: 0, resetsAt: nil).short } == ["5H", "7D", "30D", "X"])
    #expect(!Limit(label: "WEEK", used: 79.4, resetsAt: nil).isNearlyOut)
    #expect(Limit(label: "WEEK", used: 79.5, resetsAt: nil).isNearlyOut) // the orb shows 80
}

@Test func theFirstWindowOfEachGroupLeads() {
    let week = Limit(label: "WEEK", used: 0, resetsAt: nil)
    #expect([week].leads(week)) // a week-only plan: its week takes the accent
    let session = Limit(label: "SESSION", used: 0, resetsAt: nil)
    #expect([session, week].leads(session) && ![session, week].leads(week))
    var gemini = week; gemini.group = "Gemini"
    #expect([session, week, gemini].leads(gemini)) // another group's week leads its own group
}

// MARK: logins and requests

@Test func readsEachToolsLogin() {
    #expect(Credentials.claude(from: claudeLogin) == Credentials(token: "sk-claude"))
    #expect(Credentials.codex(from: codexLogin) == Credentials(token: "tok-codex", accountId: "acct-1"))
}

@Test(arguments: ["", "nope", "{}", #"{"claudeAiOauth":{"accessToken":""}}"#, #"{"tokens":{"access_token":""}}"#, #"{"tokens":{}}"#])
func aLoginWithoutATokenIsNotSignedIn(body: String) {
    #expect(Credentials.claude(from: Data(body.utf8)) == nil)
    #expect(Credentials.codex(from: Data(body.utf8)) == nil)
}

@Test func requestsCarryTheLoginToTheirOwnProvider() {
    let claude = LimitsProvider.claude.request(Credentials(token: "T"))
    #expect(claude.url?.host == "api.anthropic.com")
    #expect(claude.value(forHTTPHeaderField: "Authorization") == "Bearer T")
    #expect(claude.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    let codex = LimitsProvider.codex.request(Credentials(token: "T", accountId: "A"))
    #expect(codex.url?.host == "chatgpt.com")
    #expect(codex.value(forHTTPHeaderField: "Authorization") == "Bearer T")
    #expect(codex.value(forHTTPHeaderField: "chatgpt-account-id") == "A")
    #expect(LimitsProvider.codex.request(Credentials(token: "T")).value(forHTTPHeaderField: "chatgpt-account-id") == nil)
}

// MARK: reset text

@Test func resetTextReadsLikeTheOrb() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    func text(_ seconds: Double) -> String { ResetText.full(now.addingTimeInterval(seconds), now: now) }
    #expect(text(14 * 60) == "14m")
    #expect(text(2 * 3600 + 14 * 60) == "2h 14m")
    #expect(text(26 * 86400 + 3600) == "26d 1h")
    #expect(text(-500) == "0m")
    #expect(ResetText.short(now.addingTimeInterval(2 * 3600 + 14 * 60), now: now) == "2h")
    #expect(ResetText.short(now.addingTimeInterval(14 * 60), now: now) == "14m")
}

// MARK: settings

@Test func aiUsageSettings() {
    var data = StoreData()
    #expect(data.showAiUsage && data.aiConsent == nil)
    data.aiConsent = true
    data.showAiUsage = false
    #expect(data.aiConsent == true && !data.showAiUsage)
    data.aiConsent = nil
    #expect(data.settings["aiConsent"] == nil) // asked again, not "false"
}

@Test func usageProvidersDefaultOnAndSwitchIndependently() {
    var data = StoreData()
    #expect(LimitsProvider.allCases.allSatisfy { data.showsUsage($0) })
    data.setShowsUsage(.codex, false)
    #expect(data.showsUsage(.claude) && !data.showsUsage(.codex))
    #expect(data.usageProviders == [.claude, .antigravity])
    data.setShowsUsage(.claude, false)
    data.setShowsUsage(.antigravity, false)
    #expect(data.usageProviders.isEmpty)
}

@Test func usageStyleDefaultsToRingsAndSwitchesToOrbs() {
    var data = StoreData()
    #expect(data.usageRings)
    data.usageRings = false
    #expect(!data.usageRings && data.settings["usageStyle"] == .string("orbs"))
    data.usageRings = true
    #expect(data.usageRings)
}

// MARK: the reader

private final class Clock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

/// Plays one provider's answers in turn (the last repeats) and counts the calls.
private actor Server {
    private var script: [String: [Result<(Data, Int), URLError>]] = [:]
    private(set) var calls: [String: Int] = [:]

    func say(_ host: String, _ replies: Result<(Data, Int), URLError>...) { script[host] = replies }

    func handle(_ request: URLRequest) throws -> (Data, Int) {
        let host = request.url!.host!
        calls[host, default: 0] += 1
        var replies = script[host] ?? [.failure(URLError(.notConnectedToInternet))]
        let next = replies.count > 1 ? replies.removeFirst() : replies[0]
        script[host] = replies
        return try next.get()
    }
}



private let claudeHost = "api.anthropic.com", codexHost = "chatgpt.com"

private func makeReader(_ server: Server, _ clock: Clock, cache: URL? = nil, signedIn: Set<LimitsProvider> = [.claude, .codex]) -> LimitsReader {
    LimitsReader(cache: cache,
                 credentials: { signedIn.contains($0) ? Credentials(token: "t") : nil },
                 send: { try await server.handle($0) },
                 now: { clock.date })
}

private func claudeOnly(_ readings: [ProviderLimits]) -> Reading? { readings.first { $0.name == "Claude" }?.reading }

@Test func readerShowsEachSignedInProvider() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody))
    await server.say(codexHost, ok(codexPlusBody))
    let readings = await makeReader(server, clock).read()
    #expect(readings.map(\.name) == ["Claude", "Codex"])
    guard case .limits(let claude) = readings[0].reading, case .limits(let codex) = readings[1].reading else { Issue.record("expected limits"); return }
    #expect(claude.map(\.used) == [42.5, 100] && codex.map(\.used) == [10, 55.5])
}

@Test func aToolThatIsNotSignedInHasNoCard() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody))
    let readings = await makeReader(server, clock, signedIn: [.claude]).read()
    #expect(readings.map(\.name) == ["Claude"])
    #expect(await server.calls[codexHost] == nil) // nothing was sent for it
}

@Test(arguments: [401, 403])
func aRejectedLoginIsExpired(code: Int) async {
    let server = Server()
    await server.say(claudeHost, status(code))
    #expect(claudeOnly(await makeReader(server, Clock(), signedIn: [.claude]).read()) == .failed(.expired))
}

@Test(arguments: [status(429), status(500), .failure(URLError(.timedOut)), ok(Data("garbage".utf8))])
func aFailedCheckWithNothingBeforeIsUnavailable(reply: Result<(Data, Int), URLError>) async {
    let server = Server()
    await server.say(claudeHost, reply)
    #expect(claudeOnly(await makeReader(server, Clock(), signedIn: [.claude]).read()) == .failed(.unavailable))
}

@Test func aFailedCheckReusesTheLastGoodReading() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody), status(429))
    let reader = makeReader(server, clock, signedIn: [.claude])
    let good = claudeOnly(await reader.read())
    clock.advance(120)
    #expect(claudeOnly(await reader.read()) == good) // the 429 shows the earlier numbers
    #expect(await server.calls[claudeHost] == 2)
}

@Test func anExpiredLoginIsNotHiddenByAnOldReading() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody), status(401))
    let reader = makeReader(server, clock, signedIn: [.claude])
    _ = await reader.read()
    clock.advance(120)
    #expect(claudeOnly(await reader.read()) == .failed(.expired))
}

@Test func checksCloserThanFifteenSecondsReuseTheReading() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody))
    let reader = makeReader(server, clock, signedIn: [.claude])
    _ = await reader.read()
    clock.advance(14)
    _ = await reader.read()
    #expect(await server.calls[claudeHost] == 1)
    clock.advance(2)
    _ = await reader.read()
    #expect(await server.calls[claudeHost] == 2)
}

@Test func anUnavailableProviderEscalatesBackoffUnlessForced() async {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, status(429), status(429), status(429), status(429), ok(claudeBody))
    let reader = makeReader(server, clock, signedIn: [.claude])

    // 1st failure -> 30s backoff
    _ = await reader.read([.claude])
    clock.advance(29)
    #expect(claudeOnly(await reader.read([.claude])) == .failed(.unavailable))
    #expect(await server.calls[claudeHost] == 1)

    // force skips backoff
    _ = await reader.read([.claude], force: true)
    #expect(await server.calls[claudeHost] == 2) // 2nd failure -> 60s backoff
    clock.advance(59)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 2)
    clock.advance(2)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 3) // 3rd failure -> 120s backoff

    clock.advance(119)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 3)
    clock.advance(2)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 4) // 4th failure -> 300s backoff

    clock.advance(299)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 4)
    clock.advance(2)
    let recovered = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 5)
    if case .limits = recovered.first?.reading {} else { Issue.record("expected recovery") }
}

@Test func lastGoodReadingsSurviveARelaunch() async throws {
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-\(UUID().uuidString)/limits-cache.json")
    defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
    let clock = Clock()
    let first = Server()
    await first.say(claudeHost, ok(claudeBody))
    let good = claudeOnly(await makeReader(first, clock, cache: cache, signedIn: [.claude]).read())
    #expect(good != nil)

    clock.advance(3600)
    let second = Server() // after a relaunch the endpoint is rate limiting
    await second.say(claudeHost, status(429))
    #expect(claudeOnly(await makeReader(second, clock, cache: cache, signedIn: [.claude]).read()) == good)
}

@Test func antigravityKeepsItsLastReadingWhileClosedAndReadsAgainOnceOpen() async throws {
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-\(UUID().uuidString)/limits-cache.json")
    defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
    let clock = Clock(), server = Server()
    await server.say("127.0.0.1", ok(antigravityBody))
    let open = makeReader(server, clock, cache: cache, signedIn: [.antigravity])
    let fresh = try #require(await open.read([.antigravity]).first)
    #expect(fresh.asOf == nil && fresh.asOfText(now: clock.date) == nil) // a fresh reading has no note
    let takenAt = clock.date

    clock.advance(2 * 3600 + 600) // closed, even after a relaunch: the last reading stays with its age, nothing is sent
    let closed = makeReader(server, clock, cache: cache, signedIn: [])
    let saved = try #require(await closed.read([.antigravity]).first)
    #expect(saved.reading == fresh.reading && saved.asOf == takenAt)
    #expect(saved.asOfText(now: clock.date) == "as of 2h ago")
    #expect(saved.asOfText(now: takenAt.addingTimeInterval(30)) == "as of just now")
    #expect(saved.asOfText(now: takenAt.addingTimeInterval(14 * 60)) == "as of 14m ago")
    #expect(await closed.read([.claude]).isEmpty) // a signed-out Claude still has no card
    #expect(await server.calls["127.0.0.1"] == 1)

    _ = await makeReader(server, clock, cache: cache, signedIn: [.antigravity]).read([.antigravity]) // open again: read now
    #expect(await server.calls["127.0.0.1"] == 2)
}

private final class Asked: @unchecked Sendable { var names: [String] = [] }

@Test func aSwitchedOffProviderIsNeitherReadNorAsked() async {
    let server = Server(), asked = Asked()
    await server.say(claudeHost, ok(claudeBody))
    await server.say(codexHost, ok(codexPlusBody))
    let reader = LimitsReader(cache: nil, credentials: { asked.names.append($0.name); return Credentials(token: "t") }, send: { try await server.handle($0) })
    let readings = await reader.read([.claude])
    #expect(readings.map(\.name) == ["Claude"])
    #expect(asked.names == ["Claude"]) // Codex's login was never read
    #expect(await server.calls[codexHost] == nil)
    #expect(await reader.read([]).isEmpty)
}

@Test func failedCheckKeepsOldTimestampAndNotesStale() async throws {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody), status(429))
    let reader = makeReader(server, clock, signedIn: [.claude])
    let first = try #require(await reader.read([.claude]).first)
    let takenAt = clock.date
    #expect(first.at == takenAt)
    #expect(first.note(for: Limit(label: "SESSION", used: 42.5, resetsAt: takenAt.addingTimeInterval(3600)), now: takenAt) == nil)

    clock.advance(180) // 3 minutes later, check fails -> keeps old `at`
    let second = try #require(await reader.read([.claude]).first)
    #expect(second.at == takenAt)
    #expect(second.note(for: Limit(label: "SESSION", used: 42.5, resetsAt: takenAt.addingTimeInterval(3600)), now: clock.date) == "updated 3m ago")
    #expect(second.note(for: Limit(label: "SESSION", used: 42.5, resetsAt: clock.date.addingTimeInterval(-5)), now: clock.date) == "updating…")
}

@Test func nextResetPicksEarliestFutureReset() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let p = ProviderLimits(name: "Claude", reading: .limits([
        Limit(label: "SESSION", used: 50, resetsAt: now.addingTimeInterval(-10)),
        Limit(label: "WEEK", used: 20, resetsAt: now.addingTimeInterval(600)),
    ]), at: now)
    let p2 = ProviderLimits(name: "Codex", reading: .limits([
        Limit(label: "SESSION", used: 10, resetsAt: now.addingTimeInterval(120)),
    ]), at: now)
    #expect([p, p2].nextReset(after: now) == now.addingTimeInterval(120))
    #expect([p].nextReset(after: now.addingTimeInterval(700)) == nil)
    #expect([p, p2].pollInterval(now: now) == 30)
    let soon = ProviderLimits(name: "Codex", reading: .limits([Limit(label: "SESSION", used: 10, resetsAt: now.addingTimeInterval(5))]), at: now)
    #expect([soon].pollInterval(now: now) == 5.5)

    // cardNote prioritizes "updating…" over asOfText and stale age
    let closedAndReset = ProviderLimits(
        name: "Antigravity",
        reading: .limits([Limit(label: "SESSION", used: 10, resetsAt: now.addingTimeInterval(-1))]),
        at: now.addingTimeInterval(-300),
        asOf: now.addingTimeInterval(-300)
    )
    #expect(closedAndReset.cardNote(now: now, includeStaleAge: true) == "updating…")
    let staleOnly = ProviderLimits(
        name: "Claude",
        reading: .limits([Limit(label: "SESSION", used: 10, resetsAt: now.addingTimeInterval(600))]),
        at: now.addingTimeInterval(-240)
    )
    #expect(staleOnly.cardNote(now: now, includeStaleAge: true) == "updated 4m ago")
    #expect(staleOnly.cardNote(now: now, includeStaleAge: false) == nil)
}

@Test func forceSkipsMinGapAndPassedResetChecksImmediately() async {
    let server = Server(), clock = Clock()
    let resetSoon = clock.date.addingTimeInterval(5)
    let body = Data(#"{"five_hour":{"utilization":25,"resets_at":"\#(ISO8601DateFormatter().string(from: resetSoon))"}}"#.utf8)
    await server.say(claudeHost, ok(body), ok(body), ok(claudeBody))
    let reader = makeReader(server, clock, signedIn: [.claude])

    _ = await reader.read([.claude])
    clock.advance(2)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 1) // minGap holds

    _ = await reader.read([.claude], force: true)
    #expect(await server.calls[claudeHost] == 2) // force skips minGap

    clock.advance(4) // now past resetSoon, still < 15s since last read
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 3) // passed reset skips minGap
}

@Test func codexLocalSessionRateLimitsUpdatesReaderWithoutNetwork() async throws {
    let jsonl = Data(#"""
    {"timestamp":"2026-12-06T01:00:00Z","type":"event_msg","payload":{"type":"agent_message","message":"hi"}}
    {"timestamp":"2026-12-06T01:05:00.500Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":18.5,"window_minutes":300,"resets_at":1762000000},"secondary":{"used_percent":62,"window_minutes":10080,"resets_at":1762500000}}}}
    {"timestamp":"2026-12-06T01:06:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":null}}
    """#.utf8)
    let parsed = try #require(LimitsProvider.codexSession(from: jsonl))
    #expect(parsed.limits.map(\.label) == ["SESSION", "WEEK"])
    #expect(parsed.limits.map(\.used) == [18.5, 62])
    #expect(parsed.limits[0].resetsAt == Date(timeIntervalSince1970: 1_762_000_000))
    #expect(parsed.at != nil)

    let server = Server(), clock = Clock()
    let reader = makeReader(server, clock, signedIn: [.codex])
    let recorded = await reader.record(.codex, limits: parsed.limits, at: clock.date)
    #expect(recorded.name == "Codex" && recorded.at == clock.date)
    #expect(await server.calls[codexHost] == nil) // zero network calls

    // Older passive reading does not overwrite a newer one
    let older = await reader.record(.codex, limits: [Limit(label: "SESSION", used: 1, resetsAt: nil)], at: clock.date.addingTimeInterval(-60))
    if case .limits(let l) = older.reading { #expect(l.map(\.used) == [18.5, 62]) } else { Issue.record("expected limits") }
}

@Test(arguments: [true, false])
func cancelledFetchDoesNotBackOffAndKeepsPreviousReading(isUrlCancelled: Bool) async throws {
    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody))
    let cancelError: any Error = isUrlCancelled ? URLError(.cancelled) : CancellationError()
    final class Flag: @unchecked Sendable { var on = true }
    let cancelFlag = Flag()
    let reader = LimitsReader(
        cache: nil,
        credentials: { $0 == .claude ? Credentials(token: "t") : nil },
        send: { req in
            if cancelFlag.on { throw cancelError }
            return try await server.handle(req)
        },
        now: { clock.date }
    )

    // 1. Cancelled with no previous reading -> no card, and NO backoff
    let initial = await reader.read([.claude])
    #expect(initial.isEmpty)
    cancelFlag.on = false
    // Immediate next read succeeds (no 30s backoff)
    let first = try #require(await reader.read([.claude]).first)
    if case .limits = first.reading {} else { Issue.record("expected limits after cancellation") }

    // 2. Cancelled with a previous reading -> keeps previous reading, and NO backoff
    clock.advance(20)
    cancelFlag.on = true
    let onCancel = try #require(await reader.read([.claude]).first)
    #expect(onCancel.reading == first.reading)
    cancelFlag.on = false
    clock.advance(1)
    _ = await reader.read([.claude])
    #expect(await server.calls[claudeHost] == 2) // 1st real call + 2nd real call (not blocked)
}

@Test func corruptCacheFileRecoversCleanlyOnRead() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-corrupt-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let cache = dir.appendingPathComponent("limits-cache.json")
    try Data("{corrupt json!!!".utf8).write(to: cache)

    let server = Server(), clock = Clock()
    await server.say(claudeHost, ok(claudeBody))
    let reader = makeReader(server, clock, cache: cache, signedIn: [.claude])
    let readings = await reader.read([.claude])
    #expect(readings.count == 1)
    if case .limits(let limits) = readings[0].reading {
        #expect(limits.map(\.used) == [42.5, 100])
    } else {
        Issue.record("expected limits after recovering from corrupt cache")
    }
}

@Test func negativeAndNonNumericUtilizationAreClampedToZero() throws {
    let body = Data(#"{"five_hour":{"utilization":-25,"resets_at":"2025-11-05T12:00:00Z"},"seven_day":{"utilization":"NaN"}}"#.utf8)
    let limits = try #require(LimitsProvider.claude.parse(body))
    #expect(limits.map(\.used) == [0, 0])
}
}

