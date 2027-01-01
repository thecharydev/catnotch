import Foundation
import Testing
@testable import CatNotchCore

/// A temp folder with real files, since bookmarks point at the disk.
private struct Disk {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }

    @discardableResult func file(_ name: String, in folder: String? = nil, created: Date? = nil) throws -> URL {
        let dir = folder.map { root.appendingPathComponent($0) } ?? root
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        if let created { try FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: url.path) }
        return url
    }
}

@Suite(.tags(.unit, .filesScreenshots))
struct ShelfUnitTests {

@Test func shelfItemSurvivesAMove() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt")
    let item = FileRef(url: a)
    let moved = disk.root.appendingPathComponent("b.txt")
    try FileManager.default.moveItem(at: a, to: moved)
    let found = try #require(item.resolve())
    #expect(found.url.resolvingSymlinksInPath().path == moved.resolvingSymlinksInPath().path)
}

@Test func shelfItemFallsBackToItsPathWithoutABookmark() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt")
    #expect(FileRef(path: a.path, bookmark: nil).resolve()?.url.path == a.path)
}

@Test func goneFileResolvesToNothing() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt")
    let item = FileRef(url: a)
    try FileManager.default.removeItem(at: a)
    #expect(item.resolve() == nil)
    #expect(FileRef(path: "/no/such/file", bookmark: nil).resolve() == nil)
}

@Test func addToShelfKeepsOrderAndSkipsDuplicates() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt"), b = try disk.file("b.txt")
    var data = StoreData()
    data.addToShelf([a, b])
    data.addToShelf([a])
    #expect(data.shelf.map(\.path) == [a.path, b.path])
    #expect(data.shelf.allSatisfy { $0.bookmark != nil })
}

@Test func removeFromShelfTakesOnlyThatItem() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt"), b = try disk.file("b.txt")
    var data = StoreData()
    data.addToShelf([a, b])
    data.removeFromShelf(path: a.path)
    #expect(data.shelf.map(\.path) == [b.path])
}

@Test func removeFromShelfPathsTakesAllMatchingItems() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt"), b = try disk.file("b.txt"), c = try disk.file("c.txt")
    var data = StoreData()
    data.addToShelf([a, b, c])
    data.removeFromShelf(paths: [a.path, c.path])
    #expect(data.shelf.map(\.path) == [b.path])
}

@Test func refreshFollowsAMovedFileAndBookmarksOldPaths() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let a = try disk.file("a.txt"), c = try disk.file("c.txt")
    var data = StoreData()
    data.addToShelf([a])
    data.shelf.append(FileRef(path: c.path, bookmark: nil)) // as the import leaves it
    let moved = disk.root.appendingPathComponent("b.txt")
    try FileManager.default.moveItem(at: a, to: moved)
    data.refreshShelf()
    #expect(data.shelf[0].url?.resolvingSymlinksInPath().path == moved.resolvingSymlinksInPath().path)
    #expect(data.shelf[1].bookmark != nil)
}

@Test func refreshLeavesAGoneItemOnTheShelf() throws {
    var data = StoreData()
    data.shelf = [FileRef(path: "/no/such/file", bookmark: nil)]
    data.refreshShelf()
    #expect(data.shelf.map(\.path) == ["/no/such/file"])
}

@Test func shelfReadsOldPathsAndWritesObjects() throws {
    let old = try JSONDecoder().decode(StoreData.self, from: Data(#"{ "shelf": ["/x"] }"#.utf8))
    #expect(old.shelf == ["/x"])
    var data = StoreData()
    data.shelf = [FileRef(path: "/y", bookmark: Data([1, 2]))]
    let back = try JSONDecoder().decode(StoreData.self, from: JSONEncoder().encode(data))
    #expect(back.shelf == data.shelf)
}

@Test func photoSurvivesASaveAndReload() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let picked = try disk.file("me.png")
    var data = StoreData()
    data.photo = FileRef(url: picked)
    let back = try JSONDecoder().decode(StoreData.self, from: JSONEncoder().encode(data))
    #expect(back.photo?.resolve()?.url.lastPathComponent == "me.png")
}

@Test func screenshotFolderIsTheSetLocationElseDesktop() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(Screenshots.folder(location: nil, home: home).path == "/Users/me/Desktop")
    #expect(Screenshots.folder(location: "  ", home: home).path == "/Users/me/Desktop")
    #expect(Screenshots.folder(location: "~/Pictures/Shots", home: home).path == "/Users/me/Pictures/Shots")
    #expect(Screenshots.folder(location: "/Volumes/Big/Shots", home: home).path == "/Volumes/Big/Shots")
}

@Test func newestScreenshotsAreCapturesOnlyNewestFirst() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let now = Date()
    try disk.file("old.png", created: now - 300)
    try disk.file("mid.jpg", created: now - 200)
    try disk.file("new.png", created: now - 100)
    try disk.file("photo.jpeg", created: now - 50)  // an image, but not a capture
    try disk.file("notes.txt", created: now - 10)   // not an image
    let found = Screenshots.newest(in: disk.root, limit: 2) { $0.lastPathComponent != "photo.jpeg" }
    #expect(found.map(\.lastPathComponent) == ["new.png", "mid.jpg"])
}

@Test func newestScreenshotsOfAMissingFolderIsEmpty() {
    #expect(Screenshots.newest(in: URL(fileURLWithPath: "/no/such/folder"), limit: 3) { _ in true }.isEmpty)
}

@Test func aFolderWeMayNotReadIsBlockedAMissingOneIsNot() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let locked = disk.root.appendingPathComponent("locked")
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
    #expect(Screenshots.isBlocked(locked))
    #expect(!Screenshots.isBlocked(disk.root))
    #expect(!Screenshots.isBlocked(URL(fileURLWithPath: "/no/such/folder")))
}

@Test func theProtectedFolderNamesThePrivacyServiceToReset() {
    let home = URL(fileURLWithPath: "/Users/me")
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Users/me/Desktop"), home: home) == ["SystemPolicyDesktopFolder"])
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Users/me/Documents/Shots"), home: home) == ["SystemPolicyDocumentsFolder"])
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Users/me/Downloads"), home: home) == ["SystemPolicyDownloadsFolder"])
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Volumes/Big/Shots"), home: home) == ["SystemPolicyRemovableVolumes", "SystemPolicyNetworkVolumes"])
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Users/me/DesktopShots"), home: home).isEmpty)
    #expect(Screenshots.privacyServices(for: URL(fileURLWithPath: "/Users/me/Pictures"), home: home).isEmpty)
}

@Test func onlyABareClipboardImageCountsAsAScreenshot() {
    #expect(Screenshots.isClipboardCapture(types: ["public.png", "Apple PNG pasteboard type"]))
    #expect(Screenshots.isClipboardCapture(types: ["public.tiff"]))
    #expect(!Screenshots.isClipboardCapture(types: ["public.file-url", "public.png"]))
    #expect(!Screenshots.isClipboardCapture(types: ["public.html", "public.tiff"]))
    #expect(!Screenshots.isClipboardCapture(types: ["public.utf8-plain-text"]))
}

@Test func everyScreenshotIsListedNotOnlyTheNewest40() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let now = Date()
    for i in 0..<45 { try disk.file("shot \(i).png", created: now - Double(i)) }
    let found = Screenshots.newest(in: disk.root) { _ in true }
    #expect(found.count == 45)
    #expect(found.first?.lastPathComponent == "shot 0.png")
}

@Test func onlyTheNewestClipboardCapturesAreKept() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let now = Date()
    for i in 0..<5 { try disk.file("Clipboard \(i).png", created: now - Double(i)) }
    let kept = Screenshots.keepNewest(in: disk.root, count: 3)
    #expect(kept.map(\.lastPathComponent) == ["Clipboard 0.png", "Clipboard 1.png", "Clipboard 2.png"])
    let left = try FileManager.default.contentsOfDirectory(atPath: disk.root.path).sorted()
    #expect(left == ["Clipboard 0.png", "Clipboard 1.png", "Clipboard 2.png"])
}

@Test func aSelectionBoxSelectsEveryTileItTouches() {
    let frames = ["a": CGRect(x: 0, y: 0, width: 50, height: 50),
                  "b": CGRect(x: 60, y: 0, width: 50, height: 50),
                  "c": CGRect(x: 120, y: 0, width: 50, height: 50)]
    #expect(Screenshots.touched(by: CGRect(x: 40, y: 20, width: 30, height: 5), frames: frames) == ["a", "b"])
    #expect(Screenshots.touched(by: CGRect(x: 52, y: 0, width: 6, height: 60), frames: frames).isEmpty) // in a gap
}

@Test func keepNewestZeroDeletesImagesAndPreservesNonClipboardFiles() throws {
    let disk = try Disk()
    defer { try? FileManager.default.removeItem(at: disk.root) }
    let now = Date()
    try disk.file("Clipboard 1.png", created: now)
    try disk.file("notes.txt", created: now)
    let kept = Screenshots.keepNewest(in: disk.root, count: 0)
    #expect(kept.isEmpty)
    let left = try FileManager.default.contentsOfDirectory(atPath: disk.root.path)
    #expect(left == ["notes.txt"])
}

@Test func shelfPinningReorderingAndSafetyPreserveOriginalFiles() throws {
    let disk = try Disk()
    let a = try disk.file("a.txt")
    let b = try disk.file("b.txt")
    let c = try disk.file("c.txt")
    var data = StoreData()
    data.addToShelf([a, b, c])

    data.setPinnedShelf(paths: [c.standardizedFileURL.path], pinned: true)
    #expect(data.shelf.first?.path == c.standardizedFileURL.path)
    #expect(data.shelf.first?.pinned == true)

    data.moveShelfItem(from: b.standardizedFileURL.path, to: a.standardizedFileURL.path)
    #expect(data.shelf.map(\.path) == [c.standardizedFileURL.path, b.standardizedFileURL.path, a.standardizedFileURL.path])

    data.removeUnpinnedFromShelf()
    #expect(data.shelf.map(\.path) == [c.standardizedFileURL.path])
    // Original files must never be deleted when removed from shelf
    #expect(FileManager.default.fileExists(atPath: a.path))
    #expect(FileManager.default.fileExists(atPath: b.path))
    #expect(FileManager.default.fileExists(atPath: c.path))
}

@Test func shelfAutoCleanupOnlyRemovesExpiredUnpinnedItems() throws {
    let disk = try Disk()
    let pinnedFile = try disk.file("pinned.txt")
    let oldFile = try disk.file("old.txt")
    let freshFile = try disk.file("fresh.txt")
    let now = Date()

    var data = StoreData()
    data.addToShelf([pinnedFile, oldFile], now: now - 10 * 86_400)
    data.addToShelf([freshFile], now: now - 1 * 86_400)
    data.setPinnedShelf(paths: [pinnedFile.standardizedFileURL.path], pinned: true)

    data.cleanupShelf(olderThan: 7 * 86_400, now: now)
    #expect(data.shelf.map(\.path) == [pinnedFile.standardizedFileURL.path, freshFile.standardizedFileURL.path])
    #expect(FileManager.default.fileExists(atPath: oldFile.path))
}

@Test func screenRecordingsAndPinnedHistoryLimitsWork() throws {
    let disk = try Disk()
    let now = Date()
    let oldPinned = try disk.file("pinned.png", created: now - 500)
    let rec = try disk.file("recording.mov", created: now - 200)
    let newer = try disk.file("newer.png", created: now - 50)

    let found = Screenshots.newest(in: disk.root) { _ in true }
    #expect(found.map(\.lastPathComponent) == ["newer.png", "recording.mov", "pinned.png"])

    let limited = Screenshots.applyHistoryLimit(found, limit: 2, pinned: [oldPinned.standardizedFileURL.path])
    #expect(limited.map(\.lastPathComponent) == ["newer.png", "pinned.png"])
    #expect(Screenshots.isVideo(rec))
    #expect(!Screenshots.isVideo(newer))
}

@Test func aSelectionBoxKeepsItsStartAsTheTilesScroll() {
    let view = CGRect(x: 0, y: 0, width: 100, height: 50)
    let before = TileScroll(origin: CGPoint(x: 10, y: 30), visible: view)
    var box = SelectionBox(from: CGPoint(x: 30, y: 40), scroll: before)
    box.pointer = CGPoint(x: 130, y: 60) // past the right edge, which is at 110
    #expect(box.onContent(before) == CGRect(x: 20, y: 10, width: 80, height: 20)) // not yet past what is in view
    #expect(box.pull(before).dx > 0)
    #expect(box.pull(before).dy == 0)
    let after = TileScroll(origin: CGPoint(x: -190, y: 30), visible: view.offsetBy(dx: 200, dy: 0))
    #expect(box.onContent(after) == CGRect(x: 20, y: 10, width: 280, height: 20)) // the tiles passed over stay selected
    #expect(box.inCard(after) == CGRect(x: -170, y: 40, width: 300, height: 20))
}

@Test func aSelectionBoxFromTheHeaderMissesTilesScrolledUnderIt() {
    let scroll = TileScroll(origin: CGPoint(x: 0, y: -70), visible: CGRect(x: 0, y: 100, width: 100, height: 50)) // in view from 30 down
    var box = SelectionBox(from: CGPoint(x: 5, y: 5), scroll: scroll)
    box.pointer = CGPoint(x: 60, y: 15) // still on the header
    #expect(box.onContent(scroll).isNull)
    #expect(box.pull(scroll) == .zero) // heading down into the tiles, not up past them
    box.pointer = CGPoint(x: 60, y: 50)
    #expect(box.onContent(scroll) == CGRect(x: 5, y: 100, width: 55, height: 20))
}

@Test func reorderingKeepsPinnedItemsInFront() throws {
    let disk = try Disk()
    let paths = try ["a.txt", "b.txt", "c.txt"].map { try disk.file($0).standardizedFileURL.path }
    var data = StoreData()
    data.addToShelf(paths.map { URL(fileURLWithPath: $0) })
    data.setPinnedShelf(paths: [paths[0]], pinned: true)
    data.moveShelfItem(from: paths[2], to: paths[0]) // onto the pinned one
    #expect(data.shelf.map(\.path) == [paths[0], paths[2], paths[1]])
    data.moveShelfItem(from: paths[2], to: paths[1]) // rightwards: takes its place, after it
    #expect(data.shelf.map(\.path) == [paths[0], paths[1], paths[2]])
}
}
