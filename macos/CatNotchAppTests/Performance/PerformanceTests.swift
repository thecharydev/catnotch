import AppKit
import CoreGraphics
import Foundation
import XCTest
@testable import CatNotch
@testable import CatNotchCore

@MainActor
final class PerformanceTests: XCTestCase {
    private var tempRoots: [URL] = []

    override func tearDown() {
        for root in tempRoots {
            try? FileManager.default.removeItem(at: root)
        }
        tempRoots.removeAll()
        super.tearDown()
    }

    private func makeTempDir(prefix: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempRoots.append(dir)
        return dir
    }

    // MARK: - Core Store Init & Load

    func testCoreStoreInitAndLoadPerformance() {
        let dir = makeTempDir(prefix: "catnotch-perf-store")
        let legacy = makeTempDir(prefix: "catnotch-perf-legacy")

        // Seed realistic store data once.
        let seedStore = CatNotchStore(directory: dir, legacyDirectory: legacy)
        seedStore.update { data in
            data.tasks = (0..<100).map {
                StoreTask(id: "task-\($0)", label: "Task item \($0)", done: $0.isMultiple(of: 3), due: "2026-01-15")
            }
            data.focusLog = (0..<50).map {
                FocusSession(at: Double(1_700_000_000 + $0 * 3600), minutes: 25)
            }
        }

        let options = XCTMeasureOptions()
        options.iterationCount = 10

        measure(metrics: [XCTClockMetric(), XCTMemoryMetric()], options: options) {
            for _ in 0..<25 {
                let loaded = CatNotchStore(directory: dir, legacyDirectory: legacy)
                XCTAssertEqual(loaded.data.tasks.count, 100)
            }
        }
    }

    // MARK: - Layout & Balanced Glance Throughput

    func testNotchLayoutAndBalancedGlanceThroughput() {
        let inputs: [BalancedGlanceInput] = [
            BalancedGlanceInput(),
            BalancedGlanceInput(pendingRequestsCount: 2, pendingRequestTitle: "Allow Bash"),
            BalancedGlanceInput(workingAgentLabel: "Claude working", focusPhase: .running(secondsRemaining: 900, progress: 0.25)),
            BalancedGlanceInput(nowPlayingTitle: "Catppuccin Lo-Fi", upcomingEventLabel: "Standup in 10m"),
            BalancedGlanceInput(isDraggingFiles: true, shelfCount: 4)
        ]

        let options = XCTMeasureOptions()
        options.iterationCount = 10

        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], options: options) {
            for i in 0..<5_000 {
                let input = inputs[i % inputs.count]
                let layout = BalancedGlanceResolver.resolve(input)
                _ = NotchLayout.homeContent(tiles: [140, 180, 160], nextEvent: layout.secondary != .none)
                _ = NotchLayout.open(content: CGSize(width: 480, height: 180), closedHeight: 32)
            }
        }
    }

    // MARK: - Companion Simulation & Render

    func testCompanionSimulationAndRenderPerformance() {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let side = Int(40.0 * CompanionRenderer.overscan)
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            XCTFail("Failed to allocate CGContext for CompanionRenderer")
            return
        }

        let look = CompanionLook(character: .catppuccin, flavor: .mocha)
        var sim = CompanionSim(seed: 42, state: .working)

        let options = XCTMeasureOptions()
        options.iterationCount = 10

        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], options: options) {
            for step in 0..<240 {
                if step == 120 { sim.setState(.idle) }
                sim.update(1.0 / 60.0)
                ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
                CompanionRenderer.draw(ctx, box: 40, pose: sim.pose, look: look)
            }
        }
    }

    // MARK: - Repeated Interactions Memory Growth

    func testRepeatedInteractionsMemoryGrowth() {
        let dir = makeTempDir(prefix: "catnotch-perf-mem")
        let store = CatNotchStore(directory: dir, legacyDirectory: dir.appendingPathComponent("legacy"))
        let model = NotchModel(open: NotchLayout.open(content: NotchLayout.deskContent, closedHeight: 32))
        let pages = NotchPage.allCases

        let options = XCTMeasureOptions()
        options.iterationCount = 5

        measure(metrics: [XCTMemoryMetric(), XCTClockMetric()], options: options) {
            for i in 0..<1_000 {
                model.isOpen.toggle()
                model.page = pages[i % pages.count]
                model.flavor = Flavor.allCases[i % Flavor.allCases.count]
                store.update { data in
                    data.tasks = [StoreTask(id: "t-\(i % 5)", label: "Cycle \(i)", done: i.isMultiple(of: 2), due: nil)]
                }
            }
        }
    }

    // MARK: - Concurrent AI Sessions Burst

    func testConcurrentAISessionsBurstPerformance() {
        let dir = makeTempDir(prefix: "catnotch-perf-sessions")
        let now = Date()
        let baseSessions: [ClaudeSession] = (0..<50).map { idx in
            ClaudeSession(
                id: "session-\(idx)",
                project: "project-\(idx % 5)",
                source: idx.isMultiple(of: 2) ? .cli : .codex,
                state: idx.isMultiple(of: 3) ? .working : .idle,
                at: now.addingTimeInterval(Double(-idx * 10)),
                last: "Running step \(idx)",
                title: "Session \(idx)",
                activity: idx.isMultiple(of: 3) ? "Bash: swift test" : ""
            )
        }

        let options = XCTMeasureOptions()
        options.iterationCount = 10

        measure(metrics: [XCTClockMetric(), XCTCPUMetric()], options: options) {
            let group = DispatchGroup()
            for worker in 0..<8 {
                group.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    var archive: [String: Double] = [:]
                    for i in 0..<50 {
                        let session = baseSessions[(i + worker) % baseSessions.count]
                        if i.isMultiple(of: 7) {
                            archive[session.id] = now.timeIntervalSince1970
                        }
                        _ = ClaudeArchive.visible(baseSessions, archived: archive)
                    }
                    group.leave()
                }
            }
            group.wait()
            _ = dir
        }
    }

    // MARK: - Resource Cleanup After Teardown

    func testResourceCleanupAfterTeardown() {
        let dir = makeTempDir(prefix: "catnotch-perf-cleanup")
        let store = CatNotchStore(directory: dir, legacyDirectory: dir.appendingPathComponent("legacy"))

        weak var weakModel: NotchModel?
        weak var weakObserverBox: AnyObject?

        autoreleasepool {
            let model = NotchModel(open: NotchLayout.open(content: NotchLayout.deskContent, closedHeight: 32))
            final class Box {}
            let box = Box()
            let stopObserving = store.observe { [weak box] _ in _ = box }

            weakModel = model
            weakObserverBox = box

            stopObserving()
        }

        XCTAssertNil(weakModel, "NotchModel should deallocate cleanly after scope exit.")
        XCTAssertNil(weakObserverBox, "CatNotchStore observer closure should release captured references after stopObserving().")
    }

    // MARK: - Hardware-Gated AppKit Metrics

    func testHardwareDisplayPollingPerformance() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["CATNOTCH_PERF_HARDWARE"] == "1",
            "Hardware-dependent AppKit display polling benchmark requires CATNOTCH_PERF_HARDWARE=1"
        )

        measure(metrics: [XCTClockMetric()]) {
            for _ in 0..<100 {
                _ = NSScreen.screens.map(\.frame)
            }
        }
    }
}
