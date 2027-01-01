import Foundation

/// Errors that can occur when moving CatNotch to the Applications folder.
public enum AppInstallError: Error, Equatable, Sendable {
    case alreadyInstalled
    case permissionDenied
    case copyFailed(String)
    case swapFailed(String)
}

/// Pure logic for deciding whether CatNotch should offer "Move to Applications" and performing the install.
public enum AppInstall {
    public static let relaunchArgument = "--catnotch-relaunched-from-install"
    public static let skipPromptArgument = "--skip-move-to-applications"

    /// Standard `/Applications` directory.
    public static let systemApplications = URL(fileURLWithPath: "/Applications", isDirectory: true)

    /// User `~/Applications` directory.
    public static var userApplications: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    /// Returns true if `bundleURL` is already inside `/Applications`, `~/Applications`, or a Homebrew Caskroom.
    public static func isInApplications(
        bundleURL: URL,
        systemApplications: URL = AppInstall.systemApplications,
        userApplications: URL = AppInstall.userApplications
    ) -> Bool {
        let resolved = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let raw = bundleURL.standardizedFileURL.path
        let roots = [
            systemApplications.resolvingSymlinksInPath().standardizedFileURL.path,
            userApplications.resolvingSymlinksInPath().standardizedFileURL.path,
            "/opt/homebrew/Caskroom",
            "/usr/local/Caskroom"
        ]
        return roots.contains { root in
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return resolved.hasPrefix(prefix) || raw.hasPrefix(prefix)
        }
    }

    /// Returns true when the app is running from a read-only disk image or App Translocation path.
    public static func isDiskImageOrTranslocated(bundleURL: URL) -> Bool {
        let path = bundleURL.standardizedFileURL.path
        if path.contains("/AppTranslocation/") { return true }
        if path.hasPrefix("/Volumes/") { return true }
        return !FileManager.default.isWritableFile(atPath: bundleURL.deletingLastPathComponent().path)
    }
    /// Whether CatNotch should present the notch-native Move to Applications experience on launch.
    public static func shouldPromptMove(
        bundleURL: URL,
        isDebugBuild: Bool,
        arguments: [String] = CommandLine.arguments,
        systemApplications: URL = AppInstall.systemApplications,
        userApplications: URL = AppInstall.userApplications
    ) -> Bool {
        guard !isDebugBuild else { return false }
        guard !arguments.contains(relaunchArgument), !arguments.contains(skipPromptArgument) else { return false }
        guard bundleURL.pathExtension == "app" else { return false }
        return !isInApplications(bundleURL: bundleURL, systemApplications: systemApplications, userApplications: userApplications)
    }

    /// Resolves the target `.app` URL inside `destinationDir` (e.g. `/Applications/CatNotch.app`).
    public static func targetURL(for source: URL, in destinationDir: URL = AppInstall.systemApplications) -> URL {
        destinationDir.appendingPathComponent(source.lastPathComponent, isDirectory: true)
    }

    /// Copies `source` into `destinationDir` using a staging folder and atomic swap, stripping quarantine attributes.
    /// Leaves any existing app intact if copying or swapping fails.
    public static func install(from source: URL, to destinationDir: URL = AppInstall.systemApplications) throws -> URL {
        let fm = FileManager.default
        let target = targetURL(for: source, in: destinationDir)
        guard source.standardizedFileURL != target.standardizedFileURL else {
            throw AppInstallError.alreadyInstalled
        }
        if !fm.fileExists(atPath: destinationDir.path) {
            do {
                try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
            } catch {
                throw AppInstallError.permissionDenied
            }
        }
        guard fm.isWritableFile(atPath: destinationDir.path) else {
            throw AppInstallError.permissionDenied
        }

        let stage = destinationDir.appendingPathComponent(".\(target.lastPathComponent).install-\(UUID().uuidString)", isDirectory: true)
        let stagedApp = stage.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        let backup = destinationDir.appendingPathComponent(".\(target.lastPathComponent).old-\(UUID().uuidString)", isDirectory: true)

        defer { try? fm.removeItem(at: stage) }

        do {
            try fm.createDirectory(at: stage, withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: stagedApp)
        } catch {
            throw AppInstallError.copyFailed(error.localizedDescription)
        }

        // Strip quarantine so the relaunched app opens cleanly without Gatekeeper translocation.
        _ = run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagedApp.path])

        let hadExisting = fm.fileExists(atPath: target.path)
        do {
            if hadExisting {
                try fm.moveItem(at: target, to: backup)
            }
            do {
                try fm.moveItem(at: stagedApp, to: target)
            } catch {
                if hadExisting { try? fm.moveItem(at: backup, to: target) }
                throw error
            }
            if hadExisting {
                try? fm.removeItem(at: backup)
            }
        } catch {
            throw AppInstallError.swapFailed(error.localizedDescription)
        }

        return target
    }

    /// Launches `installedApp` after the current process (`pid`) exits, passing `relaunchArgument` so
    /// the relaunched instance does not re-prompt for installation.
    public static func relaunchCommand(installedApp: URL, pid: Int32) -> (executable: String, arguments: [String]) {
        let script = "while kill -0 $1 2>/dev/null; do sleep 0.2; done; /usr/bin/open -n \"$0\" --args \(relaunchArgument)"
        return ("/bin/sh", ["-c", script, installedApp.path, String(pid)])
    }

    /// Spawns the detached relaunch helper process so `installedApp` opens once `pid` exits.
    public static func launchRelaunch(installedApp: URL, pid: Int32) {
        let cmd = relaunchCommand(installedApp: installedApp, pid: pid)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cmd.executable)
        process.arguments = cmd.arguments
        try? process.run()
    }

    /// The shell command behind the administrator install: copies beside the target first, then swaps,
    /// so a failed copy or swap leaves the app that was there.
    static func adminInstallShell(from source: URL, to destinationDir: URL) -> String {
        func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let target = targetURL(for: source, in: destinationDir)
        let name = target.lastPathComponent
        let (src, dst) = (quoted(source.path), quoted(target.path))
        let new = quoted(destinationDir.appendingPathComponent(".\(name).new").path)
        let old = quoted(destinationDir.appendingPathComponent(".\(name).old").path)
        return "rm -rf \(new) && cp -R \(src) \(new) && { xattr -dr com.apple.quarantine \(new) || true; }"
            + " && { [ ! -e \(dst) ] || { rm -rf \(old) && mv \(dst) \(old); }; }"
            + " && { mv \(new) \(dst) || { [ ! -e \(old) ] || mv \(old) \(dst); false; }; }"
            + " || { rm -rf \(new); exit 1; }; rm -rf \(old); true"
    }

    /// Builds the AppleScript source to copy `source` into `destinationDir` with administrator privileges.
    public static func adminInstallAppleScript(from source: URL, to destinationDir: URL = AppInstall.systemApplications) -> String {
        let scriptEscaped = adminInstallShell(from: source, to: destinationDir)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(scriptEscaped)\" with administrator privileges"
    }

    /// Prompts the user for administrator privileges via AppleScript to install `source` into `destinationDir`.
    @MainActor
    public static func installWithAdminPrompt(from source: URL, to destinationDir: URL = AppInstall.systemApplications) throws -> URL {
        let target = targetURL(for: source, in: destinationDir)
        let script = adminInstallAppleScript(from: source, to: destinationDir)
        var errorInfo: NSDictionary?
        let appleScript = NSAppleScript(source: script)
        guard appleScript?.executeAndReturnError(&errorInfo) != nil else {
            throw AppInstallError.permissionDenied
        }
        return target
    }

    /// Installs `source` into `destinationDir`, falling back to an administrator prompt if `destinationDir` is not writable.
    public static func installOrPromptAdmin(from source: URL, to destinationDir: URL = AppInstall.systemApplications) async throws -> URL {
        do {
            return try await Task.detached {
                try install(from: source, to: destinationDir)
            }.value
        } catch AppInstallError.permissionDenied {
            return try await installWithAdminPrompt(from: source, to: destinationDir)
        }
    }

    @discardableResult
    private static func run(_ path: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
