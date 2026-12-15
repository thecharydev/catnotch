import AppKit
import Foundation
import Observation
import CatNotchCore

/// The Update button's state and work. Checking only reports; `install` runs only from the button.
@MainActor @Observable
final class UpdateModel {
    private(set) var state = UpdateState.idle
    /// What Settings tells about the release: the one on offer, or the one just restarted into (shown once).
    private(set) var whatsNew: WhatsNewPage?
    private(set) var lastChecked: Date?
    var isWhatsNewExpanded = false
    private var zip: ReleaseFile?
    private var next = ""
    private let store: CatNotchStore

    init(store: CatNotchStore) {
        self.store = store
        self.lastChecked = store.data.lastUpdateCheck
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

    /// Whether an update on offer has a What's new toggle in Settings.
    var canToggleWhatsNew: Bool {
        guard let page = whatsNew, !page.justUpdated else { return false }
        return hasUpdate || isInstalled
    }

    /// Whether the inline What's new card should appear in Settings.
    var showWhatsNewCard: Bool {
        guard let page = whatsNew else { return false }
        if page.justUpdated { return true }
        return (hasUpdate || isInstalled) && isWhatsNewExpanded
    }

    /// Whether the Notch shows the update arrow indicator.
    var showNotchIndicator: Bool { hasUpdate || isInstalled }

    /// Toggle visibility of the release notes for an offered update in Settings.
    func toggleWhatsNew() {
        isWhatsNewExpanded.toggle()
    }

    /// `quiet` is the automatic check: a failure changes nothing on screen and is tried again later.
    func check(quiet: Bool = false) async {
        guard !busy, !isInstalled else { return }
        let before = state
        state = .checking
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: "\(Self.releases)/latest/download/latest-mac.yml")!)
            let release = try UpdateFeed.parse(String(decoding: data, as: UTF8.self))
            let checkedAt = Date()
            store.update { $0.lastUpdateCheck = checkedAt }
            lastChecked = checkedAt
            guard UpdateFeed.isNewer(release.version, than: current) else { zip = nil; return state = .upToDate }
            (next, zip) = (release.version, release.zip)
            let info = await notes(for: release.version)
            whatsNew = WhatsNewPage(version: release.version, titles: info.titles, level: info.level, justUpdated: false)
            isWhatsNewExpanded = false
            state = .available(version: release.version)
        } catch {
            state = quiet ? before : .checkFailed
        }
    }

    /// Release builds look by themselves a little after launch and then as often as Settings says (daily by default). Waking hourly and asking
    /// `UpdateSchedule` survives sleep; the check only ever reports. Debug runs make no network calls.
    func startAutomatic() {
        guard !Self.isDebugBuild else { return }
        Task {
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                if UpdateSchedule.isDue(lastCheck: store.data.lastUpdateCheck, now: Date(), frequency: store.data.updateFrequency) { await check(quiet: true) }
                try? await Task.sleep(for: .seconds(3600))
            }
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
        if whatsNew == nil { whatsNew = page } // an update found meanwhile is the newer news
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
            return state = .unwritable
        }
        state = .downloading(percent: nil)
        do {
            guard let url = URL(string: "\(Self.releases)/download/\(next)/\(zip.url)") else { throw UpdateError.feed }
            let file = FileManager.default.temporaryDirectory.appending(path: "CatNotch-update-\(UUID().uuidString).zip")
            defer { try? FileManager.default.removeItem(at: file) }
            try await download(url, to: file, expectedSize: zip.size)
            state = .installing
            // Hashing and unzipping a large file blocks, so not on the main actor, or "Installing…" never paints.
            let installed = installed
            try await Task.detached { try UpdateInstall.install(zip: file, sha512: zip.sha512, installed: installed) }.value
            state = .installed(version: next) // the user picks when to `restart()`
        } catch {
            state = .failed // the old app is still in place
        }
    }

    private func download(_ url: URL, to file: URL, expectedSize: Int64?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let delegate = DownloadDelegate(to: file, expectedSize: expectedSize) { [weak self] percent in
                Task { @MainActor in
                    if case .downloading = self?.state { self?.state = .downloading(percent: percent) }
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
