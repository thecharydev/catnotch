import Foundation
import Testing
@testable import CatNotchCore

private let feed = """
version: 2.0.1
files:
  - url: CatNotch-2.0.1-universal-mac.zip
    sha512: dW5p
    size: 100
  - url: CatNotch-2.0.1-arm64-mac.zip
    sha512: "YXJt"
    size: 90
path: CatNotch-2.0.1-universal-mac.zip
sha512: dW5p
releaseDate: '2026-11-08T00:00:00.000Z'
"""

@Suite(.tags(.unit, .updatesInstall))
struct UpdateUnitTests {

@Test func feedPicksTheArm64ZipOverTheBridgeName() throws {
    let release = try UpdateFeed.parse(feed)
    #expect(release.version == "2.0.1")
    #expect(release.zip == ReleaseFile(url: "CatNotch-2.0.1-arm64-mac.zip", sha512: "YXJt", size: 90))
}

@Test func feedFallsBackToTheUniversalZipOfTheBridgeRelease() throws {
    let release = try UpdateFeed.parse("version: 2.0.0\nfiles:\n  - url: CatNotch-2.0.0-universal-mac.zip\n    sha512: dW5p\n")
    #expect(release.zip.url == "CatNotch-2.0.0-universal-mac.zip")
}

@Test func feedWithoutAVersionOrZipIsRejected() {
    #expect(throws: UpdateError.self) { try UpdateFeed.parse("files:\n  - url: a-mac.zip\n    sha512: x\n") }
    #expect(throws: UpdateError.self) { try UpdateFeed.parse("version: 2.0.1\nfiles:\n  - url: CatNotch.dmg\n    sha512: x\n") }
}

@Test func versionsCompareNumberByNumber() {
    #expect(UpdateFeed.isNewer("2.0.10", than: "2.0.9"))
    #expect(UpdateFeed.isNewer("2.1", than: "2.0.9"))
    #expect(!UpdateFeed.isNewer("2.0.0", than: "2.0.0"))
    #expect(!UpdateFeed.isNewer("1.9.9", than: "2.0.0"))
}

// MARK: - install, on temp folders

private func temp() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("catnotch-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeApp(_ dir: URL, _ name: String, marker: String) throws -> URL {
    let app = dir.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try marker.write(to: app.appendingPathComponent("Contents/marker"), atomically: true, encoding: .utf8)
    return app
}

private func marker(_ app: URL) throws -> String {
    try String(contentsOf: app.appendingPathComponent("Contents/marker"), encoding: .utf8)
}

/// Zips `app` the way a release does (`ditto -c -k --keepParent`) and returns the zip and its base64 sha512.
private func pack(_ app: URL, in dir: URL) throws -> (URL, String) {
    let zip = dir.appendingPathComponent("update.zip")
    let ditto = Process()
    ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    ditto.arguments = ["-c", "-k", "--keepParent", app.path, zip.path]
    try ditto.run()
    ditto.waitUntilExit()
    return (zip, try UpdateInstall.sha512(of: zip))
}

@Test func installReplacesTheAppAndLeavesNothingBehind() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    let fresh = try temp()
    defer { try? FileManager.default.removeItem(at: fresh) }
    let (zip, digest) = try pack(try makeApp(fresh, "CatNotch.app", marker: "new"), in: fresh)

    try UpdateInstall.install(zip: zip, sha512: digest, installed: installed)

    #expect(try marker(installed) == "new")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["CatNotch.app"]) // no .old, no work folder
}

@Test func swapClearsTheQuarantineFlag() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    let next = try makeApp(dir, "CatNotch-new.app", marker: "new")
    _ = try Process.output("/usr/bin/xattr", ["-w", "com.apple.quarantine", "0081;0;x;", next.path])

    try UpdateInstall.swap(next: next, installed: installed)

    #expect(try marker(installed) == "new")
    #expect(!(try Process.output("/usr/bin/xattr", [installed.path])).contains("com.apple.quarantine"))
}

@Test func aZipThatFailsItsChecksumIsRejectedAndTheOldAppStays() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    let fresh = try temp()
    defer { try? FileManager.default.removeItem(at: fresh) }
    let (zip, _) = try pack(try makeApp(fresh, "CatNotch.app", marker: "new"), in: fresh)

    #expect(throws: UpdateError.checksum) { try UpdateInstall.install(zip: zip, sha512: "wrong", installed: installed) }
    #expect(try marker(installed) == "old")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["CatNotch.app"])
}

@Test func aZipWithoutTheAppFailsAndTheOldAppStays() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    let fresh = try temp()
    defer { try? FileManager.default.removeItem(at: fresh) }
    let (zip, digest) = try pack(try makeApp(fresh, "Other.app", marker: "new"), in: fresh)

    #expect(throws: UpdateError.failed) { try UpdateInstall.install(zip: zip, sha512: digest, installed: installed) }
    #expect(try marker(installed) == "old")
}

@Test func swapPutsTheOldAppBackWhenTheMoveFails() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    // The new app sits inside the old one, so it is gone once the old one is set aside and the move fails.
    let next = try makeApp(installed.appendingPathComponent("Contents"), "new.app", marker: "new")

    #expect(throws: UpdateError.failed) { try UpdateInstall.swap(next: next, installed: installed) }
    #expect(try marker(installed) == "old")
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["CatNotch.app"])
}

@Test func aReadOnlyFolderReportsUnwritableAndTouchesNothing() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let locked = dir.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    let installed = try makeApp(locked, "CatNotch.app", marker: "old")
    let next = try makeApp(dir, "CatNotch-new.app", marker: "new")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

    #expect(!UpdateInstall.writable(locked))
    #expect(throws: UpdateError.unwritable) { try UpdateInstall.swap(next: next, installed: installed) }
    #expect(try marker(installed) == "old")
    #expect(FileManager.default.fileExists(atPath: next.path))
}

@Test func installInAReadOnlyFolderReportsUnwritableBeforeLookingAtTheZip() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let locked = dir.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    let installed = try makeApp(locked, "CatNotch.app", marker: "old")
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

    #expect(throws: UpdateError.unwritable) { try UpdateInstall.install(zip: dir.appendingPathComponent("none.zip"), sha512: "x", installed: installed) }
    #expect(try marker(installed) == "old")
}

// MARK: - Automatic check timing

@Test func firstLaunchChecksBecauseNothingWasChecked() {
    #expect(UpdateSchedule.isDue(lastCheck: nil, now: Date(timeIntervalSince1970: 1_000_000)))
}

@Test func checksAgainOnlyAfterADay() {
    let last = Date(timeIntervalSince1970: 1_000_000)
    #expect(!UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(24 * 3600 - 1)))
    #expect(UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(24 * 3600)))
}

@Test func aClockSetBackChecksRatherThanWaitingForeverToCatchUp() {
    let last = Date(timeIntervalSince1970: 1_000_000)
    #expect(UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(-3600)))
}

@Test func theFrequencySetsHowLongToWait() {
    let last = Date(timeIntervalSince1970: 1_000_000)
    #expect(!UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(3599), frequency: .hourly))
    #expect(UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(3600), frequency: .hourly))
    #expect(!UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(6 * 24 * 3600), frequency: .weekly))
    #expect(UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(7 * 24 * 3600), frequency: .weekly))
    #expect(UpdateSchedule.isDue(lastCheck: last, now: last.addingTimeInterval(30 * 24 * 3600), frequency: .monthly))
}

@Test func neverIsNeverDueAndUnsetMeansDaily() {
    #expect(!UpdateSchedule.isDue(lastCheck: nil, now: Date(), frequency: .never))
    #expect(UpdateFrequency(setting: nil) == .daily)
    #expect(UpdateFrequency(setting: "bogus") == .daily)
}

// MARK: - Release notes titles

/// The body GitHub generated for Release 2.0.7.
private let generatedBody = """
## What's Changed
* fix: read Antigravity usage from the IDE too, keep the last reading while closed by @thecharydev in https://github.com/thecharydev/catnotch/pull/82
* chore: release 2.0.7 by @thecharydev in https://github.com/thecharydev/catnotch/pull/83


**Full Changelog**: https://github.com/thecharydev/catnotch/compare/2.0.6...2.0.7
"""

@Test func notesTitlesDropTheBotWrappingAndChoreLines() {
    #expect(ReleaseNotes.titles(from: generatedBody) == ["Read Antigravity usage from the IDE too, keep the last reading while closed"])
}

@Test func notesTitlesDropTypeAndScopePrefixesAndSkipDocs() {
    let body = """
    * feat(shelf)!: Show All and icon buttons by @a in https://x/pull/1
    * docs: write PR bodies with the pr skill by @a in https://x/pull/2
    * Plain title with no prefix by @a in https://x/pull/3
    - Dash bullet works too
    """
    #expect(ReleaseNotes.titles(from: body) == ["Show All and icon buttons", "Plain title with no prefix", "Dash bullet works too"])
}

@Test func notesTitlesSkipWebsiteAndCiBullets() {
    let body = """
    * feat(website): add Google Tag Manager snippet by @a in https://x/pull/100
    * fix(Website): broken link on landing page by @a in https://x/pull/101
    * ci: bump github/codeql-action/init from 4.39.4 to 4.39.5 by @dependabot in https://x/pull/77
    * ci(deps): bump actions/checkout by @dependabot in https://x/pull/78
    * fix(notch): unify close animation by @a in https://x/pull/108
    """
    #expect(ReleaseNotes.titles(from: body) == ["Unify close animation"])
    #expect(ReleaseNotes.level(from: "* fix(website): typo\n* feat(home): add tile") == .info)
}

@Test func notesTitlesIgnoreNewContributorsAndOtherProse() {
    let body = """
    Some intro text.
    * fix: one by @a in https://x/pull/1

    ## New Contributors
    * @newbie made their first contribution in https://x/pull/1
    """
    #expect(ReleaseNotes.titles(from: body) == ["One"])
}

@Test func notesTitlesOfAnEmptyBodyAreEmpty() {
    #expect(ReleaseNotes.titles(from: "").isEmpty)
    #expect(ReleaseNotes.titles(from: "**Full Changelog**: https://x/compare/1...2").isEmpty)
}

// MARK: - What's new after a restart

@Test func whatsNewShowsOnceAfterRunningANewerVersion() {
    #expect(WhatsNew.shouldShow(seen: "2.0.6", running: "2.0.7"))
    #expect(!WhatsNew.shouldShow(seen: "2.0.7", running: "2.0.7"))
}

@Test func whatsNewIsSilentOnAFreshInstall() {
    #expect(!WhatsNew.shouldShow(seen: nil, running: "2.0.7"))
}

@Test func whatsNewIgnoresADowngrade() {
    #expect(!WhatsNew.shouldShow(seen: "2.0.8", running: "2.0.7"))
}

// MARK: - Remembered across launches

@Test func lastCheckAndAttemptAndSeenVersionSurviveARelaunchAndDefaultToNothing() throws {
    let folders = try Folders()
    defer { try? FileManager.default.removeItem(at: folders.root) }
    let first = folders.launch()
    #expect(first.data.lastUpdateCheck == nil)
    #expect(first.data.lastUpdateAttempt == nil)
    #expect(first.data.seenVersion == nil)
    let when = Date(timeIntervalSince1970: 1_790_000_000)
    let attempted = Date(timeIntervalSince1970: 1_790_000_120)
    first.update { $0.lastUpdateCheck = when; $0.lastUpdateAttempt = attempted; $0.seenVersion = "2.0.7" }
    let again = folders.launch()
    #expect(again.data.lastUpdateCheck == when)
    #expect(again.data.lastUpdateAttempt == attempted)
    #expect(again.data.seenVersion == "2.0.7")
}

@Test func retryAfterParsesNumericAndHttpDateHeaders() {
    let now = Date(timeIntervalSince1970: 1_700_000_000) // Tue, 14 Nov 2023 22:13:20 GMT
    #expect(UpdateFeed.parseRetryAfter("120", now: now) == 120)
    #expect(UpdateFeed.parseRetryAfter("Tue, 14 Nov 2023 22:18:20 GMT", now: now) == 300)
    #expect(UpdateFeed.parseRetryAfter("invalid", now: now) == nil)
    #expect(UpdateFeed.classifyHTTPFailure(statusCode: 429, retryAfterHeader: "45", now: now) == .rateLimited(retryAfter: 45))
    #expect(UpdateFeed.classifyHTTPFailure(statusCode: 503, retryAfterHeader: nil, now: now) == .httpError(statusCode: 503))
}

// MARK: - Update levels and hiding

@Test func releaseNotesLevelUsesExplicitMarkerFirst() {
    #expect(ReleaseNotes.level(from: "[critical]\n* feat: something") == .critical)
    #expect(ReleaseNotes.level(from: "## What's Changed\n[BUG]\n* feat: something") == .bugFix)
    #expect(ReleaseNotes.level(from: "[Info]\n* fix: something") == .info)
}

@Test func releaseNotesLevelFallsBackToFixOrInfo() {
    #expect(ReleaseNotes.level(from: "* fix: crash on launch\n* feat: new icon") == .bugFix)
    #expect(ReleaseNotes.level(from: "* hotfix(auth): token") == .bugFix)
    #expect(ReleaseNotes.level(from: "* feat: new icon\n* chore: release") == .info)
    #expect(ReleaseNotes.level(from: "") == .info)
}

@Test func lastCheckedTextFormatsNilAndTimestamp() {
    #expect(UpdateSchedule.lastCheckedText(nil) == "Last checked: Never")
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    let text = UpdateSchedule.lastCheckedText(date, locale: Locale(identifier: "en_US_POSIX"), calendar: Calendar(identifier: .gregorian))
    #expect(text.hasPrefix("Last checked: "))
    #expect(text != "Last checked: Never")
}

@Test func corruptNonZipFileFailsInstallAndKeepsOldApp() throws {
    let dir = try temp()
    defer { try? FileManager.default.removeItem(at: dir) }
    let installed = try makeApp(dir, "CatNotch.app", marker: "old")
    let corruptZip = dir.appendingPathComponent("corrupt.zip")
    try Data("not a zip archive at all".utf8).write(to: corruptZip)
    let digest = try UpdateInstall.sha512(of: corruptZip)

    #expect(throws: UpdateError.failed) {
        try UpdateInstall.install(zip: corruptZip, sha512: digest, installed: installed)
    }
    #expect(try marker(installed) == "old")
}

@Test func isNewerHandlesPreReleaseTagsDeterministically() {
    #expect(UpdateFeed.isNewer("2.0.1-beta.1", than: "2.0.0"))
    #expect(!UpdateFeed.isNewer("2.0.1-beta.1", than: "2.0.1"))
    #expect(UpdateFeed.isNewer("2.1.0-rc.2", than: "2.0.9"))
}
}

private extension Process {
    static func output(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
