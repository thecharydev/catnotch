import Foundation
import Testing
@testable import CatNotchCore

@MainActor
private final class MockClock {
    private(set) var current: Date
    private var waiters: [(id: UUID, deadline: Date, continuation: CheckedContinuation<Void, Error>)] = []

    init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = start
    }

    var clock: UpdateClock {
        UpdateClock(
            now: { [self] in self.current },
            sleep: { [self] seconds in
                try await self.sleep(seconds)
            }
        )
    }

    var pendingSleepCount: Int { waiters.count }

    func sleep(_ seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        let id = UUID()
        let deadline = current.addingTimeInterval(seconds)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                waiters.append((id: id, deadline: deadline, continuation: continuation))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelWaiter(id: id)
            }
        }
    }

    func advance(by seconds: TimeInterval) async {
        // Let any recently spawned Tasks register their sleep deadlines at the current virtual time.
        for _ in 0..<5 { await Task.yield() }
        current = current.addingTimeInterval(seconds)
        await drainDueWaiters()
    }

    func setNow(_ date: Date) async {
        current = date
        await drainDueWaiters()
    }

    private func drainDueWaiters() async {
        for _ in 0..<20 {
            await Task.yield()
            let ready = waiters.filter { $0.deadline <= current }
            guard !ready.isEmpty else { continue }
            waiters.removeAll { $0.deadline <= current }
            for waiter in ready {
                waiter.continuation.resume()
            }
            await Task.yield()
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
    }
}

@MainActor
private func makeStore(frequency: UpdateFrequency = .hourly, lastCheck: Date? = nil) throws -> (Folders, CatNotchStore) {
    let folders = try Folders()
    let store = folders.launch()
    store.update {
        $0.updateFrequency = frequency
        $0.lastUpdateCheck = lastCheck
    }
    return (folders, store)
}

@Suite(.tags(.unit, .updatesInstall))
struct UpdateSchedulerUnitTests {

@MainActor
@Test func freshInstallChecksPromptlyAndPersistsSuccessTimestamp() async throws {
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    let mockClock = MockClock()
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 10)
    #expect(fetchCount == 0)

    await mockClock.advance(by: 10)
    #expect(fetchCount == 1)
    #expect(scheduler.state == .upToDate)
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
    #expect(store.data.lastUpdateCheck == mockClock.current)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(3600))
}

@MainActor
@Test func launchWithOverdueCheckTriggersPromptly() async throws {
    let mockClock = MockClock()
    let twoHoursAgo = mockClock.current.addingTimeInterval(-7200)
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: twoHoursAgo)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 10)
    await mockClock.advance(by: 10)
    #expect(fetchCount == 1)
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
}

@MainActor
@Test func launchBeforeNextScheduledCheckWaitsRemainingInterval() async throws {
    let mockClock = MockClock()
    let twentyMinutesAgo = mockClock.current.addingTimeInterval(-1200)
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: twentyMinutesAgo)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 10)
    await mockClock.advance(by: 10)
    #expect(fetchCount == 0)
    #expect(scheduler.nextScheduledCheck == twentyMinutesAgo.addingTimeInterval(3600))

    // 39 more minutes -> still not due (59m total)
    await mockClock.advance(by: 39 * 60)
    #expect(fetchCount == 0)

    // 1 more minute -> 60m total, now due
    await mockClock.advance(by: 60)
    #expect(fetchCount == 1)
}

@MainActor
@Test func allFrequenciesScheduleExactIntervalsAndNeverDisables() async throws {
    let cases: [(UpdateFrequency, TimeInterval)] = [
        (.hourly, 3600),
        (.daily, 24 * 3600),
        (.weekly, 7 * 24 * 3600),
        (.monthly, 30 * 24 * 3600),
    ]

    for (frequency, interval) in cases {
        let mockClock = MockClock()
        let (folders, store) = try makeStore(frequency: frequency, lastCheck: mockClock.current)
        defer { try? FileManager.default.removeItem(at: folders.root) }
        var fetchCount = 0
        let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
            fetchCount += 1
            return .upToDate(version: "2.0.11")
        }
        scheduler.startAutomatic(initialDelay: 0)
        await mockClock.advance(by: 0)
        #expect(fetchCount == 0)

        await mockClock.advance(by: interval - 1)
        #expect(fetchCount == 0)

        await mockClock.advance(by: 1)
        #expect(fetchCount == 1)
    }

    let mockClock = MockClock()
    let (neverFolders, neverStore) = try makeStore(frequency: .never, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: neverFolders.root) }
    var neverCount = 0
    let neverScheduler = UpdateScheduler(store: neverStore, clock: mockClock.clock) {
        neverCount += 1
        return .upToDate(version: "2.0.11")
    }
    neverScheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 100_000)
    #expect(neverCount == 0)
    #expect(neverScheduler.nextScheduledCheck == nil)
}

@MainActor
@Test func changingFrequencyWhileRunningAppliesImmediatelyAndCancelsOldTimer() async throws {
    let mockClock = MockClock()
    let twoHoursAgo = mockClock.current.addingTimeInterval(-7200)
    let (folders, store) = try makeStore(frequency: .daily, lastCheck: twoHoursAgo)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0) // 2h < 24h

    // Switch to hourly: 2h > 1h so it should check immediately
    store.update { $0.updateFrequency = .hourly }
    scheduler.handleFrequencyChanged(.hourly)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(mockClock.pendingSleepCount == 1)
}

@MainActor
@Test func disablingAndReEnablingCancelsAndResumesSchedule() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(mockClock.pendingSleepCount == 1)

    store.update { $0.updateFrequency = .never }
    scheduler.handleFrequencyChanged(.never)
    await mockClock.advance(by: 7200)
    #expect(fetchCount == 0)
    #expect(scheduler.nextScheduledCheck == nil)

    // Re-enable to hourly: 2 hours have passed, so it should check immediately
    store.update { $0.updateFrequency = .hourly }
    scheduler.handleFrequencyChanged(.hourly)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
}

@MainActor
@Test func systemSleepAcrossMultipleIntervalsChecksOncePromptlyOnWake() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)

    // Simulate Mac sleeping overnight (12 hours) without waking the timer, then waking
    await mockClock.setNow(mockClock.current.addingTimeInterval(12 * 3600))
    scheduler.handleSystemWake()
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
}

@MainActor
@Test func systemWakeBeforeDueDateDoesNotCheckEarly() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)

    await mockClock.advance(by: 1800) // 30 minutes
    scheduler.handleSystemWake()
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)
    #expect(mockClock.pendingSleepCount == 1)
}

@MainActor
@Test func networkDisconnectionAndReconnectionSkipsOfflineAndChecksOnReconnect() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock, isOnline: false) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)
    #expect(scheduler.state == .checkFailed)
    #expect(scheduler.lastSuccessfulCheck == nil)
    #expect(store.data.lastUpdateCheck == nil)

    scheduler.handleConnectivityChanged(isOnline: true)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(scheduler.state == .upToDate)
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
}

@MainActor
@Test func failedRequestsUseBoundedRetryBackoffAndResetOnSuccess() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var shouldFail = true
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return shouldFail ? .failed(.network) : .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(scheduler.state == .checkFailed)
    #expect(scheduler.consecutiveFailures == 1)
    #expect(scheduler.lastSuccessfulCheck == nil)
    #expect(store.data.lastUpdateCheck == nil)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(60))

    // Backoff 1: 60s
    await mockClock.advance(by: 60)
    #expect(fetchCount == 2)
    #expect(scheduler.consecutiveFailures == 2)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(120))

    // Backoff 2: 120s -> succeed now
    shouldFail = false
    await mockClock.advance(by: 120)
    #expect(fetchCount == 3)
    #expect(scheduler.consecutiveFailures == 0)
    #expect(scheduler.state == .upToDate)
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(3600))
}

@MainActor
@Test func rateLimitingRespectsRetryAfterHeader() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .failed(.rateLimited(retryAfter: 600))
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(600))

    await mockClock.advance(by: 599)
    #expect(fetchCount == 1)
    await mockClock.advance(by: 1)
    #expect(fetchCount == 2)
}

@MainActor
@Test func concurrentManualAndAutomaticChecksCoalesceToSingleRequest() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0
    var gate: CheckedContinuation<UpdateCheckResult, Never>?

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return await withCheckedContinuation { continuation in
            gate = continuation
        }
    }

    let autoTask = Task { await scheduler.checkNow(manual: false, trigger: .timer) }
    for _ in 0..<5 { await Task.yield() }
    #expect(fetchCount == 1)
    #expect(scheduler.isChecking)

    let manualTask = Task { await scheduler.checkNow(manual: true, trigger: .manual) }
    for _ in 0..<5 { await Task.yield() }
    #expect(fetchCount == 1)

    gate?.resume(returning: .upToDate(version: "2.0.11"))
    await autoTask.value
    await manualTask.value
    #expect(fetchCount == 1)
    #expect(scheduler.state == .upToDate)
}

@MainActor
@Test func restartPreservesScheduleWithoutResetting() async throws {
    let folders = try Folders()
    defer { try? FileManager.default.removeItem(at: folders.root) }
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let firstLaunch = folders.launch()
    firstLaunch.update {
        $0.updateFrequency = .hourly
        $0.lastUpdateCheck = t0
    }

    // Relaunch 45 minutes later
    let mockClock = MockClock(start: t0.addingTimeInterval(45 * 60))
    let secondLaunch = folders.launch()
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: secondLaunch, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)
    #expect(scheduler.nextScheduledCheck == t0.addingTimeInterval(3600))

    // Fires 15 minutes after relaunch (60 minutes after t0)
    await mockClock.advance(by: 15 * 60)
    #expect(fetchCount == 1)
}

@MainActor
@Test func availableReleaseAndInvalidResponseUpdateStateCorrectly() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    let zip = ReleaseFile(url: "CatNotch-2.0.12-arm64-mac.zip", sha512: "abc", size: 123)
    var nextResult: UpdateCheckResult = .failed(.invalidResponse)

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        nextResult
    }

    await scheduler.checkNow(manual: true)
    #expect(scheduler.state == .checkFailed)
    #expect(scheduler.lastSuccessfulCheck == nil)
    #expect(scheduler.lastAttemptedCheck == mockClock.current)

    nextResult = .available(version: "2.0.12", zip: zip)
    await mockClock.advance(by: 5)
    await scheduler.checkNow(manual: true)
    #expect(scheduler.state == .available(version: "2.0.12"))
    #expect(scheduler.lastSuccessfulCheck == mockClock.current)
}

@MainActor
@Test func duplicateStartAutomaticCallsDoNotCreateDuplicateTimers() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    scheduler.startAutomatic(initialDelay: 0)
    scheduler.startAutomatic(initialDelay: 10)
    await mockClock.advance(by: 3600)
    #expect(fetchCount == 1)
    #expect(mockClock.pendingSleepCount == 1)
}

@MainActor
@Test func systemClockChangesTriggerOverdueCheckImmediately() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)

    // System clock moved backwards by 2 hours
    await mockClock.setNow(mockClock.current.addingTimeInterval(-7200))
    scheduler.handleSystemClockChanged()
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
}

@Test func nextCheckTextFormatsScheduledOverdueAndDisabledStates() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let future = now.addingTimeInterval(3600)
    let past = now.addingTimeInterval(-60)
    let locale = Locale(identifier: "en_US_POSIX")
    let calendar = Calendar(identifier: .gregorian)

    #expect(UpdateSchedule.nextCheckText(future, now: now, state: .idle, frequency: .never, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(future, now: now, state: .checking, frequency: .hourly, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(past, now: now, state: .downloading(percent: 50), frequency: .hourly, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(past, now: now, state: .installing, frequency: .hourly, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(past, now: now, state: .installed(version: "2.0.12"), frequency: .hourly, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(nil, now: now, state: .idle, frequency: .hourly, locale: locale, calendar: calendar) == nil)
    #expect(UpdateSchedule.nextCheckText(past, now: now, state: .checkFailed, frequency: .hourly, locale: locale, calendar: calendar) == "Update check overdue")

    let scheduled = UpdateSchedule.nextCheckText(future, now: now, state: .upToDate, frequency: .hourly, locale: locale, calendar: calendar)
    #expect(scheduled?.hasPrefix("Next check: ") == true)
}

@MainActor
@Test func backoffCapsAtHourlyAndRateLimitCapsAtOneDay() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .daily, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var nextResult: UpdateCheckResult = .failed(.network)

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        nextResult
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)

    let expectedSteps: [TimeInterval] = [60, 120, 300, 900, 1800, 3600, 3600]
    for (index, step) in expectedSteps.enumerated() {
        #expect(scheduler.consecutiveFailures == index + 1)
        #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(step))
        await mockClock.advance(by: step)
    }

    // Rate limit with excessive Retry-After clamps to 24h max.
    nextResult = .failed(.rateLimited(retryAfter: 999_999))
    await mockClock.advance(by: 3600)
    #expect(scheduler.nextScheduledCheck == mockClock.current.addingTimeInterval(24 * 3600))
}

@MainActor
@Test func stopAutomaticCancelsPendingTimersAndSkipsWhileInstalled() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: mockClock.current)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(mockClock.pendingSleepCount == 1)

    scheduler.stopAutomatic()
    await mockClock.advance(by: 7200)
    #expect(fetchCount == 0)
    #expect(!scheduler.isAutomaticStarted)

    scheduler.setInstallState(.installed(version: "2.0.12"))
    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 0)
}

@MainActor
@Test func backwardClockJumpWithActiveRetryClearsRetryAndChecksImmediately() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var shouldFail = true
    var fetchCount = 0

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return shouldFail ? .failed(.network) : .upToDate(version: "2.0.11")
    }

    scheduler.startAutomatic(initialDelay: 0)
    await mockClock.advance(by: 0)
    #expect(fetchCount == 1)
    #expect(scheduler.hasPendingRetry)

    shouldFail = false
    await mockClock.setNow(mockClock.current.addingTimeInterval(-3600))
    scheduler.handleSystemClockChanged()
    await mockClock.advance(by: 0)
    #expect(fetchCount == 2)
    #expect(scheduler.state == .upToDate)
    #expect(!scheduler.hasPendingRetry)
}

@MainActor
@Test func checkNowWhileAlreadyCheckingCoalescesToExistingInFlightCheck() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var fetchCount = 0
    var gate: CheckedContinuation<UpdateCheckResult, Never>?

    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) {
        fetchCount += 1
        return await withCheckedContinuation { gate = $0 }
    }

    let first = Task { await scheduler.checkNow(manual: true, trigger: .manual) }
    for _ in 0..<5 { await Task.yield() }
    #expect(scheduler.isChecking)
    #expect(fetchCount == 1)

    let second = Task { await scheduler.checkNow(manual: true, trigger: .manual) }
    for _ in 0..<5 { await Task.yield() }
    #expect(fetchCount == 1)

    gate?.resume(returning: .upToDate(version: "2.0.11"))
    await first.value
    await second.value
    #expect(fetchCount == 1)
    #expect(scheduler.state == .upToDate)
}

@MainActor
@Test func failedCheckKeepsTheUpdateOnOffer() async throws {
    let mockClock = MockClock()
    let (folders, store) = try makeStore(frequency: .hourly, lastCheck: nil)
    defer { try? FileManager.default.removeItem(at: folders.root) }
    var nextResult: UpdateCheckResult = .available(version: "2.0.12", zip: ReleaseFile(url: "a.zip", sha512: "abc", size: 1))
    let scheduler = UpdateScheduler(store: store, clock: mockClock.clock) { nextResult }

    await scheduler.checkNow(manual: true)
    nextResult = .failed(.network)
    await scheduler.checkNow(manual: true)
    #expect(scheduler.state == .available(version: "2.0.12"))
    scheduler.handleConnectivityChanged(isOnline: false)
    await scheduler.checkNow(manual: false, trigger: .timer)
    #expect(scheduler.state == .available(version: "2.0.12"))
    nextResult = .upToDate(version: "2.0.11")
    await scheduler.checkNow(manual: true)
    #expect(scheduler.state == .upToDate)
}
}
