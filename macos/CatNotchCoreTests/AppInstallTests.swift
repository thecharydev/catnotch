import Foundation
import Testing
@testable import CatNotchCore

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
