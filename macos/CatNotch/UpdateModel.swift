import AppKit
import Foundation
import Network
import Observation
import CatNotchCore

/// The Update button's state and work. Checking only reports; `install` runs only from the button.
@MainActor @Observable
final class UpdateModel {
    private(set) var state = UpdateState.idle
    /// What Settings tells about the release: the one on offer, or the one just restarted into (shown once).
    private(set) var whatsNew: WhatsNewPage?
    private(set) var lastChecked: Date?
    private(set) var lastAttempted: Date?
    private(set) var nextScheduledCheck: Date?
    var isWhatsNewExpanded = false
    private var zip: ReleaseFile?
    private var next = ""
    private let store: CatNotchStore
    private var scheduler: UpdateScheduler!
    private var observedFrequency: UpdateFrequency
    private var observersInstalled = false
    nonisolated(unsafe) private var storeUnsubscribe: (() -> Void)?
    nonisolated(unsafe) private var wakeObserver: NSObjectProtocol?
    nonisolated(unsafe) private var clockObserver: NSObjectProtocol?
    nonisolated(unsafe) private var pathMonitor: NWPathMonitor?

    private static let checkSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    init(store: CatNotchStore) {
        self.store = store
        self.observedFrequency = store.data.updateFrequency
        self.lastChecked = store.data.lastUpdateCheck
        self.lastAttempted = store.data.lastUpdateAttempt
        self.scheduler = UpdateScheduler(
            store: store,
            clock: .live,
            fetcher: { [weak self] in
                guard let self else { return .failed(.network) }
                return await self.fetchFeed()
            },
            onStateChange: { [weak self] in
                self?.syncFromScheduler()
            }
        )
        self.nextScheduledCheck = UpdateSchedule.nextCheckDate(
            lastCheck: lastChecked,
            now: Date(),
            frequency: observedFrequency
        )
    }

    deinit {
        teardownObservers()
    }

    static let releases = "https://github.com/thecharydev/catnotch/releases"
    private let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private let installed = Bundle.main.bundleURL

    var version: String { current }
    var busy: Bool {
        switch state {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    var isProgressVisible: Bool {
        switch state {
        case .downloading, .installing: true
        default: false
        }
    }

    var isInstalled: Bool { if case .installed = state { true } else { false } }
    /// A newer version is known and not installed yet.
    var hasUpdate: Bool { zip != nil && !isInstalled }

    /// Whether What's new can be toggled in Settings (for an offered, installed, or just-updated release).
    var canToggleWhatsNew: Bool {
        guard let page = whatsNew else { return false }
        return page.justUpdated || hasUpdate || isInstalled
    }

    /// Whether the inline What's new card should appear in Settings.
    var showWhatsNewCard: Bool {
        canToggleWhatsNew && isWhatsNewExpanded
    }

    /// Whether the Notch shows the update arrow indicator.
    var showNotchIndicator: Bool { hasUpdate || isInstalled }

    /// Toggle visibility of the release notes for an offered update in Settings.
    func toggleWhatsNew() {
        isWhatsNewExpanded.toggle()
    }

    /// Runs an update check (`quiet: false` for manual checks, `quiet: true` for automatic checks).
    func check(quiet: Bool = false) async {
        await scheduler.checkNow(manual: !quiet, trigger: quiet ? .automatic : .manual)
    }

    /// Release builds evaluate updates shortly after launch and schedule dynamically using `UpdateScheduler`
    /// with wake, clock-change, connectivity, and frequency-change observers. Debug runs make no network calls.
    func startAutomatic() {
        guard !Self.isDebugBuild else { return }
        installObserversIfNeeded()
        scheduler.startAutomatic(initialDelay: 10)
    }

    func stopAutomatic() {
        scheduler.stopAutomatic()
        teardownObservers()
        observersInstalled = false
    }

    nonisolated private func teardownObservers() {
        storeUnsubscribe?()
        storeUnsubscribe = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let clockObserver {
            NotificationCenter.default.removeObserver(clockObserver)
            self.clockObserver = nil
        }
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func syncFromScheduler() {
        state = scheduler.state
        lastChecked = scheduler.lastSuccessfulCheck
        lastAttempted = scheduler.lastAttemptedCheck
        nextScheduledCheck = scheduler.nextScheduledCheck
    }

    private func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true

        storeUnsubscribe = store.observe { [weak self] data in
            Task { @MainActor [weak self] in
                guard let self, data.updateFrequency != self.observedFrequency else { return }
                self.observedFrequency = data.updateFrequency
                self.scheduler.handleFrequencyChanged(data.updateFrequency)
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduler.handleSystemWake()
            }
        }

        clockObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduler.handleSystemClockChanged()
            }
        }

        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.scheduler.handleConnectivityChanged(isOnline: online)
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.thecharydev.catnotch.update.network"))
        pathMonitor = monitor
    }

    func fetchFeed() async -> UpdateCheckResult {
        guard let url = URL(string: "\(Self.releases)/latest/download/latest-mac.yml") else {
            return .failed(.invalidResponse)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, response) = try await Self.checkSession.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
                return .failed(UpdateFeed.classifyHTTPFailure(statusCode: http.statusCode, retryAfterHeader: retryAfter))
            }
            let release = try UpdateFeed.parse(String(decoding: data, as: UTF8.self))
            guard UpdateFeed.isNewer(release.version, than: current) else {
                zip = nil
                return .upToDate(version: release.version)
            }
            (next, zip) = (release.version, release.zip)
            let info = await notes(for: release.version)
            whatsNew = WhatsNewPage(version: release.version, titles: info.titles, level: info.level, justUpdated: false)
            isWhatsNewExpanded = false
            return .available(version: release.version, zip: release.zip)
        } catch is UpdateError {
            return .failed(.invalidResponse)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return .failed(.offline)
            default:
                return .failed(.network)
            }
        } catch {
            return .failed(.network)
        }
    }

    /// After a restart into a newer version: its notes, once. True when Settings should open on them.
    func showWhatsNewIfUpdated() async -> Bool {
        guard !Self.isDebugBuild else { return false }
        let show = WhatsNew.shouldShow(seen: store.data.seenVersion, running: current)
        if show || store.data.seenVersion == nil { store.update { $0.seenVersion = current } }
        guard show else { return false }
        let info = await notes(for: current)
        let page = WhatsNewPage(version: current, titles: info.titles, level: info.level, justUpdated: true)
        if whatsNew == nil {
            whatsNew = page // an update found meanwhile is the newer news
            isWhatsNewExpanded = false
        }
        return true
    }

    /// The release's short note titles and level from its GitHub Release; empty/info when unavailable.
    private func notes(for version: String) async -> (titles: [String], level: UpdateLevel) {
        struct Release: Decodable { let body: String? }
        guard let url = URL(string: "https://api.github.com/repos/thecharydev/catnotch/releases/tags/\(version)"),
              let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let release = try? JSONDecoder().decode(Release.self, from: data),
              let body = release.body else { return ([], .info) }
        return (ReleaseNotes.titles(from: body), ReleaseNotes.level(from: body))
    }

    /// Download, check and swap in, then wait for `restart()`. Only ever called from the Update button.
    private static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    func install() async {
        // `failed` may retry: the release it failed on is still the one offered.
        guard state == .failed || { if case .available = state { true } else { false } }(), let zip else { return }
        guard !Self.isDebugBuild else { return } // a debug run is a build product, not an installed app
        // A disk image or read-only folder cannot be replaced: say so before downloading, and point at the Release.
        guard UpdateInstall.writable(installed.deletingLastPathComponent()) else {
            NSWorkspace.shared.open(URL(string: "\(Self.releases)/latest")!)
            scheduler.setInstallState(.unwritable)
            return
        }
        scheduler.setInstallState(.downloading(percent: nil))
        do {
            guard let url = URL(string: "\(Self.releases)/download/\(next)/\(zip.url)") else { throw UpdateError.feed }
            let file = FileManager.default.temporaryDirectory.appending(path: "CatNotch-update-\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: file) }
            try await download(url, to: file, expectedSize: zip.size)
            scheduler.setInstallState(.installing)
            // Hashing and unzipping a large file blocks, so not on the main actor, or "Installing…" never paints.
            let installed = installed
            try await Task.detached { try UpdateInstall.install(zip: file, sha512: zip.sha512, installed: installed) }.value
            scheduler.setInstallState(.installed(version: next)) // the user picks when to `restart()`
        } catch {
            scheduler.setInstallState(.failed) // the old app is still in place
        }
    }

    private func download(_ url: URL, to file: URL, expectedSize: Int64?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegate(to: file, expectedSize: expectedSize) { [weak self] percent in
                Task { @MainActor in
                    if case .downloading = self?.state { self?.scheduler.setInstallState(.downloading(percent: percent)) }
                }
            } completion: { result in
                continuation.resume(with: result)
            }
            let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
            delegate.session = session
            session.downloadTask(with: url).resume()
        }
    }

    /// A detached `open` starts the new app once this process has exited (opening earlier would only focus it).
    func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", installed.path, String(ProcessInfo.processInfo.processIdentifier)]
        try? process.run()
        AppDelegate.isRelaunching = true
        NSApp.terminate(nil)
    }
}

/// What the What's new section of Settings shows.
struct WhatsNewPage {
    let version: String
    let titles: [String]
    let level: UpdateLevel
    /// True for the one shown after a restart into the version; false for an update still on offer.
    let justUpdated: Bool
}

/// Streams a release zip to `destination` and reports whole percents (or `nil` when total size is unknown).
private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let expectedSize: Int64?
    private let report: @Sendable (Int?) -> Void
    private var completion: ((Result<Void, Error>) -> Void)?
    private var shown: Int? = -1
    private var moveError: Error?
    var session: URLSession?

    init(to destination: URL, expectedSize: Int64?, report: @escaping @Sendable (Int?) -> Void, completion: @escaping (Result<Void, Error>) -> Void) {
        self.destination = destination
        self.expectedSize = expectedSize
        self.report = report
        self.completion = completion
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        let knownTotal = total > 0 ? total : (expectedSize ?? 0)
        let next: Int? = knownTotal > 0 ? min(100, max(1, Int(done * 100 / knownTotal))) : nil
        guard next != shown else { return }
        shown = next
        report(next)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            moveError = UpdateError.failed
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let finish = completion
        completion = nil
        self.session = nil
        session.finishTasksAndInvalidate()
        if let error = error ?? moveError {
            finish?(.failure(error))
        } else {
            finish?(.success(()))
        }
    }
}
