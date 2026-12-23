import CoreGraphics
import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.smoke))
struct CoreSmokeTests {
    @Test func bundleID() {
        #expect(CatNotchCore.bundleID == "com.thecharydev.catnotch")
    }

    @Test @MainActor func storeInitReadWriteInTempDir() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }

        let dir = root.appendingPathComponent("CatNotch")
        let legacy = root.appendingPathComponent("DeskNotch")
        let store = CatNotchStore(directory: dir, legacyDirectory: legacy)
        #expect(store.data.tasks.isEmpty)

        store.addTask("Smoke task", due: "2026-12-23")
        #expect(store.data.tasks.count == 1)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("catnotch-store.json").path))

        let reloaded = CatNotchStore(directory: dir, legacyDirectory: legacy)
        #expect(reloaded.data.tasks.first?.label == "Smoke task")
        #expect(reloaded.data.tasks.first?.due == "2026-12-23")
    }

    @Test func notchSizeClosed() {
        let hardware = NotchSize.closed(screenWidth: 1512, safeTop: 37, leftWidth: 640, rightWidth: 640)
        #expect(hardware == CGSize(width: 232, height: 37))

        let external = NotchSize.closed(screenWidth: 1920, safeTop: 0, leftWidth: nil, rightWidth: nil)
        #expect(external == NotchSize.fallback)
    }

    @Test func balancedGlanceResolve() {
        let layout = BalancedGlanceResolver.resolve(BalancedGlanceInput(
            closedCompanion: true,
            closedClock: true,
            workingAgentLabel: "Claude",
            nowPlayingTitle: "Track 1"
        ))
        #expect(layout.showLeftCompanion)
        #expect(layout.showCompanionAlertDot)
        #expect(layout.center == .aiWorking(label: "Claude"))
        #expect(layout.secondary == .musicArt)
        #expect(layout.showRightClock)
        #expect(!layout.centerClockFallback)
    }

    @Test func companionSimUpdate() {
        var sim = CompanionSim(seed: 1.0, state: .idle)
        sim.update(0.016)
        #expect(sim.pose.w.reduce(0, +) > 0.99)
        #expect(sim.pose.w.reduce(0, +) < 1.01)

        sim.setState(.working, immediately: false)
        sim.update(0.016)
        #expect(sim.state == .working)
    }

    @Test func updateFeedParse() throws {
        let yaml = """
        version: 2.1.0
        files:
          - url: CatNotch-2.1.0-arm64-mac.zip
            sha512: abcdef==
            size: 12345
        """
        let parsed = try UpdateFeed.parse(yaml)
        #expect(parsed.version == "2.1.0")
        #expect(parsed.zip == ReleaseFile(url: "CatNotch-2.1.0-arm64-mac.zip", sha512: "abcdef==", size: 12345))
    }
}
