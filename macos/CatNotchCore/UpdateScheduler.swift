import Foundation
import os

private let updateLogger = Logger(subsystem: "com.thecharydev.catnotch", category: "update")

/// Why an automatic or manual update check failed.
public enum UpdateCheckFailure: Equatable, Sendable {
    case offline
    case rateLimited(retryAfter: TimeInterval?)
    case httpError(statusCode: Int)
    case invalidResponse
    case network
}

/// Outcome of fetching and parsing the update feed.
public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(version: String)
    case available(version: String, zip: ReleaseFile)
    case failed(UpdateCheckFailure)
}

/// Controllable clock and sleep seam for deterministic scheduling tests.
public struct UpdateClock: Sendable {
    public let now: @MainActor @Sendable () -> Date
    public let sleep: @Sendable (TimeInterval) async throws -> Void

    public init(
        now: @escaping @MainActor @Sendable () -> Date,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void
    ) {
        self.now = now
        self.sleep = sleep
    }

    public static let live = UpdateClock(
        now: { Date() },
        sleep: { seconds in
            guard seconds > 0 else { return }
            try await Task.sleep(for: .seconds(seconds))
        }
    )
}

/// What triggered an automatic or manual update evaluation.
public enum UpdateTrigger: String, Sendable {
    case launch
    case timer
    case wake
    case clockChanged
    case connectivityRestored
    case frequencyChanged
    case retry
    case manual
    case automatic
}

/// Coordinates automatic and manual update checks, retry backoff, wake/clock/network events, and persisted timestamps.
@MainActor
public final class UpdateScheduler {
    public typealias Fetcher = @MainActor @Sendable () async -> UpdateCheckResult

    private static let backoffSteps: [TimeInterval] = [60, 120, 300, 900, 1800, 3600]
    private static let maxRateLimitDelay: TimeInterval = 24 * 3600

    public private(set) var state: UpdateState = .idle
    public private(set) var lastSuccessfulCheck: Date?
    public private(set) var lastAttemptedCheck: Date?
    public private(set) var nextScheduledCheck: Date?
    public private(set) var consecutiveFailures: Int = 0
    public private(set) var isOnline: Bool = true
    public private(set) var isAutomaticStarted: Bool = false

    public var isChecking: Bool { state == .checking }
    public var hasPendingRetry: Bool { retryAt != nil }

    private let store: CatNotchStore
    private let clock: UpdateClock
    private let fetcher: Fetcher
    private let onStateChange: (@MainActor () -> Void)?

    private var retryAt: Date?
    nonisolated(unsafe) private var scheduledTask: Task<Void, Never>?
    private var scheduleGeneration: UInt64 = 0
    nonisolated(unsafe) private var inFlightCheck: Task<Void, Never>?

    public init(
        store: CatNotchStore,
        clock: UpdateClock = .live,
        isOnline: Bool = true,
        fetcher: @escaping Fetcher,
        onStateChange: (@MainActor () -> Void)? = nil
    ) {
        self.store = store
        self.clock = clock
        self.isOnline = isOnline
        self.fetcher = fetcher
        self.onStateChange = onStateChange
        self.lastSuccessfulCheck = store.data.lastUpdateCheck
        self.lastAttemptedCheck = store.data.lastUpdateAttempt
    }

    deinit {
        scheduledTask?.cancel()
        inFlightCheck?.cancel()
    }

    /// Starts automatic update scheduling. Safe to call multiple times; duplicate calls are ignored.
    public func startAutomatic(initialDelay: TimeInterval = 10) {
        guard !isAutomaticStarted else {
            updateLogger.debug("Automatic update scheduler already started; ignoring duplicate start")
            return
        }
        isAutomaticStarted = true
        let frequency = store.data.updateFrequency
        guard frequency.interval != nil else {
            cancelScheduledTimer()
            nextScheduledCheck = nil
            onStateChange?()
            updateLogger.info("Automatic update checks disabled (frequency=never)")
            return
        }

        if initialDelay > 0 {
            let now = clock.now()
            let fireAt = now.addingTimeInterval(initialDelay)
            if let due = UpdateSchedule.nextCheckDate(
                lastCheck: lastSuccessfulCheck,
                now: now,
                frequency: frequency,
                retryAt: retryAt
            ) {
                nextScheduledCheck = due <= now ? fireAt : due
            }
            onStateChange?()
            updateLogger.info("Scheduled initial update evaluation in \(Int(initialDelay), privacy: .public)s (frequency=\(frequency.rawValue, privacy: .public))")
            scheduleTimer(delay: initialDelay, trigger: .launch)
        } else {
            Task { @MainActor [weak self] in
                await self?.evaluateAndSchedule(trigger: .launch)
            }
        }
    }

    /// Stops automatic scheduling and cancels any pending timer.
    public func stopAutomatic() {
        isAutomaticStarted = false
        cancelScheduledTimer()
        nextScheduledCheck = nil
        onStateChange?()
        updateLogger.info("Stopped automatic update scheduler")
    }

    /// Applies an external state change from install/download flows.
    public func setInstallState(_ newState: UpdateState) {
        state = newState
        onStateChange?()
    }

    /// Re-evaluates scheduling immediately when the user changes `updateFrequency`.
    public func handleFrequencyChanged(_ frequency: UpdateFrequency) {
        cancelScheduledTimer()
        retryAt = nil
        consecutiveFailures = 0

        guard frequency.interval != nil else {
            nextScheduledCheck = nil
            onStateChange?()
            updateLogger.info("Automatic update frequency changed to never; cancelled pending schedule")
            return
        }

        updateLogger.info("Automatic update frequency changed to \(frequency.rawValue, privacy: .public)")
        guard isAutomaticStarted else {
            nextScheduledCheck = UpdateSchedule.nextCheckDate(
                lastCheck: lastSuccessfulCheck,
                now: clock.now(),
                frequency: frequency
            )
            onStateChange?()
            return
        }

        Task { @MainActor [weak self] in
            await self?.evaluateAndSchedule(trigger: .frequencyChanged)
        }
    }

    /// Re-evaluates scheduling promptly when macOS wakes from sleep.
    public func handleSystemWake() {
        guard isAutomaticStarted else { return }
        updateLogger.info("System woke from sleep; re-evaluating update schedule")
        Task { @MainActor [weak self] in
            await self?.evaluateAndSchedule(trigger: .wake)
        }
    }

    /// Re-evaluates scheduling when the system clock changes.
    public func handleSystemClockChanged() {
        guard isAutomaticStarted else { return }
        updateLogger.info("System clock changed; re-evaluating update schedule")
        Task { @MainActor [weak self] in
            await self?.evaluateAndSchedule(trigger: .clockChanged)
        }
    }

    /// Updates connectivity state and triggers an overdue/retry check when connectivity returns.
    public func handleConnectivityChanged(isOnline: Bool) {
        let wasOnline = self.isOnline
        self.isOnline = isOnline
        guard !wasOnline, isOnline else { return }
        guard isAutomaticStarted, store.data.updateFrequency.interval != nil else { return }

        let now = clock.now()
        let isDue = UpdateSchedule.isDue(
            lastCheck: lastSuccessfulCheck,
            now: now,
            frequency: store.data.updateFrequency
        )
        guard isDue || retryAt != nil else { return }

        updateLogger.info("Connectivity restored with overdue/pending check; re-evaluating")
        Task { @MainActor [weak self] in
            await self?.evaluateAndSchedule(trigger: .connectivityRestored)
        }
    }

    /// Evaluates whether a check is currently due; if so runs it, otherwise schedules the next timer.
    public func evaluateAndSchedule(trigger: UpdateTrigger) async {
        guard isAutomaticStarted else { return }
        let frequency = store.data.updateFrequency
        guard let interval = frequency.interval else {
            cancelScheduledTimer()
            nextScheduledCheck = nil
            updateLogger.debug("Check skipped (\(trigger.rawValue, privacy: .public)): automatic checks disabled")
            return
        }

        if isBusyWithInstallOrInstalled {
            cancelScheduledTimer()
            updateLogger.debug("Check skipped (\(trigger.rawValue, privacy: .public)): install in progress or already installed")
            return
        }

        let now = clock.now()
        if let pendingRetry = retryAt {
            let remaining = pendingRetry.timeIntervalSince(now)
            if remaining > 0 {
                // Connectivity restoration or clock changes clear pending retry so we don't wait across a backward clock jump.
                if trigger == .connectivityRestored || trigger == .clockChanged {
                    retryAt = nil
                } else {
                    nextScheduledCheck = pendingRetry
                    updateLogger.debug("Retry not yet due (\(trigger.rawValue, privacy: .public)); next retry in \(Int(remaining), privacy: .public)s")
                    scheduleTimer(delay: remaining, trigger: .retry)
                    return
                }
            } else {
                retryAt = nil
            }
        }

        if UpdateSchedule.isDue(lastCheck: lastSuccessfulCheck, now: now, frequency: frequency) {
            await checkNow(manual: false, trigger: trigger)
        } else if let due = UpdateSchedule.nextCheckDate(lastCheck: lastSuccessfulCheck, now: now, frequency: frequency) {
            let delay = max(0, due.timeIntervalSince(now))
            nextScheduledCheck = due
            onStateChange?()
            updateLogger.info("Check not due (\(trigger.rawValue, privacy: .public)); next check in \(Int(delay), privacy: .public)s (interval=\(Int(interval), privacy: .public)s)")
            scheduleTimer(delay: delay, trigger: .timer)
        }
    }

    /// Runs an immediate check (manual or automatic), enforcing single-flight execution.
    public func checkNow(manual: Bool, trigger: UpdateTrigger = .manual) async {
        if let existing = inFlightCheck {
            updateLogger.debug("Check requested (\(trigger.rawValue, privacy: .public)) while check already in flight; coalescing")
            if manual {
                await existing.value
            }
            return
        }
        guard !isBusyWithInstallOrInstalled else {
            updateLogger.debug("Check skipped (\(trigger.rawValue, privacy: .public)): install in progress or already installed")
            return
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeCheck(manual: manual, trigger: trigger)
        }
        inFlightCheck = task
        await task.value
        inFlightCheck = nil
    }

    /// A failed check says nothing about an update already on offer, so that stays on offer.
    private static func afterFailure(_ before: UpdateState) -> UpdateState {
        switch before {
        case .available, .failed, .unwritable: before
        default: .checkFailed
        }
    }

    private func executeCheck(manual: Bool, trigger: UpdateTrigger) async {
        let before = state
        if !manual && !isOnline {
            let now = clock.now()
            lastAttemptedCheck = now
            store.update { $0.lastUpdateAttempt = now }
            state = Self.afterFailure(before)
            scheduleRetry(from: now, failure: .offline)
            onStateChange?()
            updateLogger.warning("Automatic check skipped (\(trigger.rawValue, privacy: .public)): offline")
            return
        }

        cancelScheduledTimer()
        state = .checking
        let attemptTime = clock.now()
        lastAttemptedCheck = attemptTime
        store.update { $0.lastUpdateAttempt = attemptTime }
        onStateChange?()
        updateLogger.info("Starting update check (manual=\(manual, privacy: .public), trigger=\(trigger.rawValue, privacy: .public))")

        let result = await fetcher()
        let finishedAt = clock.now()

        switch result {
        case .upToDate(let version):
            recordSuccess(at: finishedAt, newState: .upToDate)
            updateLogger.info("Update check succeeded: up to date (latest=\(version, privacy: .public))")

        case .available(let version, _):
            recordSuccess(at: finishedAt, newState: .available(version: version))
            updateLogger.info("Update check succeeded: new version available (\(version, privacy: .public))")

        case .failed(let failure):
            state = Self.afterFailure(before)
            scheduleRetry(from: finishedAt, failure: failure)
            onStateChange?()
        }
    }

    private func recordSuccess(at finishedAt: Date, newState: UpdateState) {
        consecutiveFailures = 0
        retryAt = nil
        lastSuccessfulCheck = finishedAt
        store.update {
            $0.lastUpdateCheck = finishedAt
            $0.lastUpdateAttempt = finishedAt
        }
        state = newState
        scheduleAfterSuccess(from: finishedAt)
        onStateChange?()
    }

    private func scheduleAfterSuccess(from now: Date) {
        guard isAutomaticStarted, let interval = store.data.updateFrequency.interval else {
            nextScheduledCheck = nil
            return
        }
        let nextDue = now.addingTimeInterval(interval)
        nextScheduledCheck = nextDue
        updateLogger.info("Next automatic check due in \(Int(interval), privacy: .public)s")
        scheduleTimer(delay: interval, trigger: .timer)
    }

    private func scheduleRetry(from now: Date, failure: UpdateCheckFailure) {
        consecutiveFailures += 1
        guard isAutomaticStarted, let interval = store.data.updateFrequency.interval else {
            retryAt = nil
            nextScheduledCheck = nil
            updateLogger.error("Update check failed (kind=\(String(describing: failure), privacy: .public)); automatic retry disabled")
            return
        }

        let delay = retryDelay(attempt: consecutiveFailures, interval: interval, failure: failure)
        let target = now.addingTimeInterval(delay)
        retryAt = target
        nextScheduledCheck = target
        updateLogger.warning("Update check failed (kind=\(String(describing: failure), privacy: .public), attempt=\(self.consecutiveFailures, privacy: .public)); retry in \(Int(delay), privacy: .public)s")
        scheduleTimer(delay: delay, trigger: .retry)
    }

    private func retryDelay(attempt: Int, interval: TimeInterval, failure: UpdateCheckFailure) -> TimeInterval {
        let index = min(max(0, attempt - 1), Self.backoffSteps.count - 1)
        let base = min(Self.backoffSteps[index], interval)
        if case .rateLimited(let retryAfter) = failure, let retryAfter, retryAfter > 0 {
            return min(max(base, retryAfter), Self.maxRateLimitDelay)
        }
        return base
    }

    private func scheduleTimer(delay: TimeInterval, trigger: UpdateTrigger) {
        cancelScheduledTimer()
        scheduleGeneration &+= 1
        let generation = scheduleGeneration
        let clampedDelay = max(0, delay)

        scheduledTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.clock.sleep(clampedDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, self.scheduleGeneration == generation, self.isAutomaticStarted else { return }
            await self.evaluateAndSchedule(trigger: trigger)
        }
    }

    private func cancelScheduledTimer() {
        scheduleGeneration &+= 1
        scheduledTask?.cancel()
        scheduledTask = nil
    }

    private var isBusyWithInstallOrInstalled: Bool {
        switch state {
        case .downloading, .installing, .installed: true
        default: false
        }
    }
}
