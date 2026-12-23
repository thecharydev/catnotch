import Foundation
import Testing
@testable import CatNotchCore

/// An old DeskNotch store as the Electron app wrote it, with keys the native store does not import.
let oldStore = """
{
  "todos": [{ "id": "a", "label": "Ship it", "done": false, "due": "2026-11-05" }, { "id": "b", "label": "Rest", "done": true }],
  "settings": { "notchStyle": "glass", "focusMinutes": 25, "showMusic": true, "favoriteApps": ["/Applications/Mail.app"], "dockSize": null },
  "photo": "data:image/png;base64,AAAA",
  "shelf": ["/Users/me/a.png"],
  "pins": [],
  "focusLog": [{ "at": 1762000000000, "minutes": 25 }],
  "reminders": [],
  "aiConsent": true,
  "claudeHooks": { "enabled": true, "token": "t", "port": 47821 }
}
"""

/// A temp support folder with an old DeskNotch folder beside it.
final class Folders {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var new: URL { root.appendingPathComponent("CatNotch") }
    var old: URL { root.appendingPathComponent("DeskNotch") }
    var oldFile: URL { old.appendingPathComponent("desknotch-store.json") }

    init(oldContents: String? = oldStore) throws {
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        if let oldContents { try Data(oldContents.utf8).write(to: oldFile) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func launch() -> CatNotchStore { CatNotchStore(directory: new, legacyDirectory: old) }
}

@Suite(.tags(.unit, .settingsPersistence))
struct CatNotchStoreUnitTests {

@Test func firstLaunchImportsTheOldStore() throws {
    let store = try Folders().launch()
    #expect(store.data.tasks == [
        StoreTask(id: "a", label: "Ship it", done: false, due: "2026-11-05"),
        StoreTask(id: "b", label: "Rest", done: true, due: nil),
    ])
    #expect(store.data.focusLog == [FocusSession(at: 1762000000000, minutes: 25)])
    #expect(store.data.shelf == ["/Users/me/a.png"])
    #expect(store.data.settings["notchStyle"] == .string("glass"))
    #expect(store.data.settings["focusMinutes"] == .number(25))
    #expect(store.data.settings["favoriteApps"] == .array([.string("/Applications/Mail.app")]))
}

@Test func importKeepsTheOldPhotoAsAFile() throws {
    let folders = try Folders(oldContents: #"{ "photo": "data:image/jpeg;base64,AQID" }"#)
    let photo = try #require(folders.launch().data.photo)
    #expect(photo.path == folders.new.appendingPathComponent("photo.jpg").path)
    #expect(try Data(contentsOf: URL(fileURLWithPath: photo.path)) == Data([1, 2, 3]))
    // And no photo, or one that is not an image, imports as none.
    #expect(try Folders(oldContents: #"{ "photo": null }"#).launch().data.photo == nil)
    #expect(try Folders(oldContents: #"{ "photo": "javascript:alert(1)" }"#).launch().data.photo == nil)
}

@Test func importLeavesTheOldFileByteIdentical() throws {
    let folders = try Folders()
    let before = try Data(contentsOf: folders.oldFile)
    let store = folders.launch()
    store.update { $0.tasks.removeAll() }
    _ = folders.launch()
    #expect(try Data(contentsOf: folders.oldFile) == before)
}

@Test func theImportIsWrittenToCatNotchStoreJson() throws {
    let folders = try Folders()
    _ = folders.launch()
    #expect(FileManager.default.fileExists(atPath: folders.new.appendingPathComponent("catnotch-store.json").path))
}

@Test func secondLaunchKeepsNewerDataAndDoesNotReimport() throws {
    let folders = try Folders()
    folders.launch().update { $0.tasks = [StoreTask(id: "z", label: "Newer", done: false, due: nil)] }
    #expect(folders.launch().data.tasks.map(\.id) == ["z"])
}

@Test func corruptNewStoreStartsCleanAndIsKeptAside() throws {
    let folders = try Folders()
    try FileManager.default.createDirectory(at: folders.new, withIntermediateDirectories: true)
    try Data("{ not json".utf8).write(to: folders.new.appendingPathComponent("catnotch-store.json"))
    let store = folders.launch()
    #expect(store.data == StoreData()) // not re-imported over the user's data
    #expect(FileManager.default.fileExists(atPath: folders.new.appendingPathComponent("catnotch-store.unreadable.json").path))
}

@Test func newStoreMissingAKeyStillLoads() throws {
    let folders = try Folders()
    try FileManager.default.createDirectory(at: folders.new, withIntermediateDirectories: true)
    try Data(#"{ "shelf": ["/x"] }"#.utf8).write(to: folders.new.appendingPathComponent("catnotch-store.json"))
    #expect(folders.launch().data.shelf == ["/x"])
}

@Test func focusLogSurvivesARelaunch() throws {
    let folders = try Folders()
    _ = folders.launch()
    #expect(folders.launch().data.focusLog == [FocusSession(at: 1762000000000, minutes: 25)])
}

@Test func missingOldStoreStartsEmpty() throws {
    let store = try Folders(oldContents: nil).launch()
    #expect(store.data == StoreData())
}

@Test func corruptOldStoreStartsEmpty() throws {
    let store = try Folders(oldContents: "{ not json").launch()
    #expect(store.data == StoreData())
}

@Test func aSettingChangedOnOneDisplayShowsOnTheOthers() throws {
    let store = try Folders().launch()
    var seenOnA: JSONValue?, seenOnB: JSONValue?
    _ = store.observe { seenOnA = $0.settings["notchStyle"] }
    _ = store.observe { seenOnB = $0.settings["notchStyle"] }
    store.update { $0.settings["notchStyle"] = .string("transparent") } // one display changes it
    #expect(seenOnA == .string("transparent"))
    #expect(seenOnB == .string("transparent"))
}

@Test func anUnchangedUpdateDoesNotNotify() throws {
    let store = try Folders().launch()
    var calls = 0
    _ = store.observe { _ in calls += 1 }
    store.update { _ in }
    #expect(calls == 0)
}

@Test func stoppedObserversAreNotCalled() throws {
    let store = try Folders().launch()
    var calls = 0
    let stop = store.observe { _ in calls += 1 }
    stop()
    store.update { $0.shelf = ["/x"] }
    #expect(calls == 0)
}

@Test func displaySelectionDefaultsToPrimaryAndIsKeptAcrossLaunches() throws {
    let folders = try Folders(oldContents: nil)
    let store = folders.launch()
    #expect(store.data.displaySelection == .primary)

    for choice in [DisplaySelection.all, .chosen(42), .primary] {
        store.update { $0.displaySelection = choice }
        #expect(folders.launch().data.displaySelection == choice)
    }
}

@Test func displaySelectionChangeReachesObservers() throws {
    let store = try Folders(oldContents: nil).launch()
    var seen: [DisplaySelection] = []
    _ = store.observe { seen.append($0.displaySelection) }
    store.update { $0.displaySelection = .all }
    #expect(seen == [.all])
}

@Test func importedDisplaySettingIsRead() throws {
    let folders = try Folders(oldContents: #"{ "settings": { "selectedDisplayId": "all" } }"#)
    #expect(folders.launch().data.displaySelection == .all)
}

@Test func claudeHooksCompletionModeDefaultsToSmartAndRoundTrips() throws {
    let folders = try Folders(oldContents: nil)
    let store = folders.launch()
    #expect(store.data.claudeHooks.completionMode == .smart)

    for mode in AgentCompletionNotificationMode.allCases {
        store.update { $0.claudeHooks.completionMode = mode }
        #expect(folders.launch().data.claudeHooks.completionMode == mode)
    }
}

@Test func multiDisplaySettingsDefaultAndPersistAcrossLaunches() throws {
    let folders = try Folders(oldContents: nil)
    let store = folders.launch()
    #expect(store.data.externalBarLayout == .balancedGlance)
    #expect(store.data.externalBarWidth == 240)
    #expect(store.data.agentNotificationDisplay == .activeDisplay)
    #expect(store.data.independentDisplayInteraction == true)

    store.update {
        $0.externalBarLayout = .compactPill
        $0.externalBarWidth = 260
        $0.agentNotificationDisplay = .primaryDisplay
        $0.independentDisplayInteraction = false
    }

    let reloaded = folders.launch()
    #expect(reloaded.data.externalBarLayout == .compactPill)
    #expect(reloaded.data.externalBarWidth == 260)
    #expect(reloaded.data.agentNotificationDisplay == .primaryDisplay)
    #expect(reloaded.data.independentDisplayInteraction == false)
}

@Test func multiDisplaySettingsDecodeMissingKeysAndClampWidth() throws {
    let folders = try Folders(oldContents: nil)
    try FileManager.default.createDirectory(at: folders.new, withIntermediateDirectories: true)

    // Missing new keys -> safe defaults.
    try Data(#"{ "tasks": [] }"#.utf8).write(to: folders.new.appendingPathComponent("catnotch-store.json"))
    let missingKeys = folders.launch()
    #expect(missingKeys.data.externalBarLayout == .balancedGlance)
    #expect(missingKeys.data.externalBarWidth == 240)
    #expect(missingKeys.data.agentNotificationDisplay == .activeDisplay)
    #expect(missingKeys.data.independentDisplayInteraction == true)

    // Out-of-range widths on decode and mutation -> clamped to 200...280.
    try Data(#"{ "externalBarWidth": 120 }"#.utf8).write(to: folders.new.appendingPathComponent("catnotch-store.json"))
    #expect(folders.launch().data.externalBarWidth == 200)

    try Data(#"{ "externalBarWidth": 900 }"#.utf8).write(to: folders.new.appendingPathComponent("catnotch-store.json"))
    let store = folders.launch()
    #expect(store.data.externalBarWidth == 280)

    store.update { $0.externalBarWidth = 150 }
    #expect(store.data.externalBarWidth == 200)
    store.update { $0.externalBarWidth = 500 }
    #expect(store.data.externalBarWidth == 280)
}

@Test @MainActor func concurrentMainActorUpdatesPersistAllChanges() async throws {
    let folders = try Folders(oldContents: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    let store = folders.launch()

    await withTaskGroup(of: Void.self) { group in
        for i in 0..<20 {
            group.addTask { @MainActor in
                store.update { $0.shelf.append("/tmp/file-\(i)") }
            }
        }
    }

    #expect(store.data.shelf.count == 20)
    #expect(folders.launch().data.shelf.count == 20)
}
}
