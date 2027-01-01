import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .updatesInstall))
struct AppInstallUnitTests {

@Test func detectsApplicationsAndHomebrewPaths() {
    let sysApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let usrApps = URL(fileURLWithPath: "/Users/alice/Applications", isDirectory: true)

    #expect(AppInstall.isInApplications(bundleURL: URL(fileURLWithPath: "/Applications/CatNotch.app"), systemApplications: sysApps, userApplications: usrApps))
    #expect(AppInstall.isInApplications(bundleURL: URL(fileURLWithPath: "/Users/alice/Applications/CatNotch.app"), systemApplications: sysApps, userApplications: usrApps))
    #expect(AppInstall.isInApplications(bundleURL: URL(fileURLWithPath: "/opt/homebrew/Caskroom/catnotch/2.0.11/CatNotch.app"), systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.isInApplications(bundleURL: URL(fileURLWithPath: "/Volumes/CatNotch/CatNotch.app"), systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.isInApplications(bundleURL: URL(fileURLWithPath: "/Users/alice/Downloads/CatNotch.app"), systemApplications: sysApps, userApplications: usrApps))
}

@Test func shouldPromptRespectsDebugFlagsAndRelaunchArgument() {
    let sysApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let usrApps = URL(fileURLWithPath: "/Users/alice/Applications", isDirectory: true)
    let dmgApp = URL(fileURLWithPath: "/Volumes/CatNotch/CatNotch.app")

    #expect(AppInstall.shouldPromptMove(bundleURL: dmgApp, isDebugBuild: false, arguments: [], systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.shouldPromptMove(bundleURL: dmgApp, isDebugBuild: true, arguments: [], systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.shouldPromptMove(bundleURL: dmgApp, isDebugBuild: false, arguments: [AppInstall.relaunchArgument], systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.shouldPromptMove(bundleURL: dmgApp, isDebugBuild: false, arguments: [AppInstall.skipPromptArgument], systemApplications: sysApps, userApplications: usrApps))
    #expect(!AppInstall.shouldPromptMove(bundleURL: URL(fileURLWithPath: "/Applications/CatNotch.app"), isDebugBuild: false, arguments: [], systemApplications: sysApps, userApplications: usrApps))
}

@Test func installsAndReplacesExistingAppAtomically() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("catnotch-install-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }

    let dmg = root.appendingPathComponent("dmg", isDirectory: true)
    let apps = root.appendingPathComponent("Applications", isDirectory: true)
    try fm.createDirectory(at: dmg, withIntermediateDirectories: true)
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)

    let sourceApp = dmg.appendingPathComponent("CatNotch.app", isDirectory: true)
    try fm.createDirectory(at: sourceApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try "new".write(to: sourceApp.appendingPathComponent("Contents/version"), atomically: true, encoding: .utf8)

    let existingApp = apps.appendingPathComponent("CatNotch.app", isDirectory: true)
    try fm.createDirectory(at: existingApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try "old".write(to: existingApp.appendingPathComponent("Contents/version"), atomically: true, encoding: .utf8)

    let installed = try AppInstall.install(from: sourceApp, to: apps)
    #expect(installed == existingApp)
    let version = try String(contentsOf: installed.appendingPathComponent("Contents/version"), encoding: .utf8)
    #expect(version == "new")

    let leftovers = try fm.contentsOfDirectory(atPath: apps.path)
    #expect(leftovers == ["CatNotch.app"])
}

@Test func relaunchCommandIncludesRelaunchFlag() {
    let app = URL(fileURLWithPath: "/Applications/CatNotch.app")
    let cmd = AppInstall.relaunchCommand(installedApp: app, pid: 1234)
    #expect(cmd.executable == "/bin/sh")
    #expect(cmd.arguments.count == 4)
    #expect(cmd.arguments[1].contains(AppInstall.relaunchArgument))
    #expect(cmd.arguments.contains(app.path))
    #expect(cmd.arguments.contains("1234"))
}

@Test func detectsDiskImageAndTranslocatedBundlePaths() throws {
    #expect(AppInstall.isDiskImageOrTranslocated(bundleURL: URL(fileURLWithPath: "/Volumes/CatNotch/CatNotch.app")))
    #expect(AppInstall.isDiskImageOrTranslocated(bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/UUID/d/CatNotch.app")))

    let fm = FileManager.default
    let writableDir = fm.temporaryDirectory.appendingPathComponent("catnotch-writable-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: writableDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: writableDir) }

    let writableApp = writableDir.appendingPathComponent("CatNotch.app")
    #expect(!AppInstall.isDiskImageOrTranslocated(bundleURL: writableApp))

    let readOnlyDir = fm.temporaryDirectory.appendingPathComponent("catnotch-ro-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path)
        try? fm.removeItem(at: readOnlyDir)
    }
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
    let readOnlyApp = readOnlyDir.appendingPathComponent("CatNotch.app")
    #expect(AppInstall.isDiskImageOrTranslocated(bundleURL: readOnlyApp))
}
@Test func adminInstallAppleScriptEscapesQuotesAndTargetsDestination() {
    let source = URL(fileURLWithPath: "/Volumes/Bob's \"DMG\"/CatNotch.app")
    let dest = URL(fileURLWithPath: "/Applications", isDirectory: true)
    let script = AppInstall.adminInstallAppleScript(from: source, to: dest)

    #expect(script.hasPrefix("do shell script \""))
    #expect(script.hasSuffix("\" with administrator privileges"))
    #expect(script.contains(#"Bob'\\''s \"DMG\""#))
    #expect(script.contains("/Applications/CatNotch.app"))
}

@Test func installFailsWhenSourceBundleIsMissing() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("catnotch-missing-src-\(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let apps = root.appendingPathComponent("Applications", isDirectory: true)
    try fm.createDirectory(at: apps, withIntermediateDirectories: true)
    let missingSource = root.appendingPathComponent("Missing.app", isDirectory: true)

    #expect(throws: AppInstallError.self) {
        _ = try AppInstall.install(from: missingSource, to: apps)
    }
}

@Test func installFailsWithPermissionDeniedWhenDestinationIsUnwritable() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("catnotch-unwritable-dest-\(UUID().uuidString)", isDirectory: true)
    defer {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("ReadOnlyApps").path)
        try? fm.removeItem(at: root)
    }
    let source = root.appendingPathComponent("CatNotch.app", isDirectory: true)
    try fm.createDirectory(at: source.appendingPathComponent("Contents"), withIntermediateDirectories: true)

    let roApps = root.appendingPathComponent("ReadOnlyApps", isDirectory: true)
    try fm.createDirectory(at: roApps, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roApps.path)

    #expect(throws: AppInstallError.permissionDenied) {
        _ = try AppInstall.install(from: source, to: roApps)
    }
}

@Test func relaunchCommandPreservesSpacesInInstalledAppPath() {
    let app = URL(fileURLWithPath: "/Applications/My Apps/CatNotch Beta.app")
    let cmd = AppInstall.relaunchCommand(installedApp: app, pid: 5678)
    #expect(cmd.executable == "/bin/sh")
    #expect(cmd.arguments[2] == "/Applications/My Apps/CatNotch Beta.app")
    #expect(cmd.arguments[3] == "5678")
    #expect(cmd.arguments[1].contains("\"$0\""))
}

@Test func adminInstallReplacesTheAppAndKeepsItWhenTheCopyFails() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("catnotch admin's \(UUID().uuidString)", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let apps = root.appendingPathComponent("Applications", isDirectory: true)
    let source = root.appendingPathComponent("dmg/CatNotch.app", isDirectory: true)
    let installed = apps.appendingPathComponent("CatNotch.app", isDirectory: true)
    for (app, text) in [(source, "new"), (installed, "old")] {
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try text.write(to: app.appendingPathComponent("version"), atomically: true, encoding: .utf8)
    }
    func run(_ source: URL) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", AppInstall.adminInstallShell(from: source, to: apps)]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
    func version() throws -> String { try String(contentsOf: installed.appendingPathComponent("version"), encoding: .utf8) }

    #expect(try run(root.appendingPathComponent("gone/CatNotch.app")) != 0)
    #expect(try version() == "old")
    #expect(try run(source) == 0)
    #expect(try version() == "new")
    #expect(try fm.contentsOfDirectory(atPath: apps.path) == ["CatNotch.app"]) // nothing staged is left
}
}
