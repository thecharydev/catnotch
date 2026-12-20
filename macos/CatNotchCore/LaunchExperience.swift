import Foundation

/// Top-level launch experience mode for the primary Notch panel.
public enum LaunchMode: Equatable, Sendable {
    case idle
    case moveToApplications
    case welcome
    case onboarding
}

extension StoreData {
    /// Whether the one-time first-launch welcome animation has already been shown (or suppressed for existing users).
    public var hasCompletedWelcome: Bool {
        get {
            if case .bool(let value)? = settings["hasCompletedWelcome"] { return value }
            return false
        }
        set { settings["hasCompletedWelcome"] = .bool(newValue) }
    }

    /// True when the store already holds data from a prior version (tasks, focus log, shelf, photo, or saved settings).
    /// Used to ensure existing users updating CatNotch never see the first-launch welcome animation.
    public var hasExistingUserData: Bool {
        if settings["hasCompletedWelcome"] != nil { return true }
        return !tasks.isEmpty || !focusLog.isEmpty || !shelf.isEmpty || photo != nil || !settings.isEmpty
    }
}

/// Coordinates installation prompting and the one-time first-launch welcome animation.
public enum LaunchExperience {
    /// Resolves the initial launch mode before any session mutations occur.
    /// - Parameters:
    ///   - data: Current persisted `StoreData`.
    ///   - shouldPromptMove: Output of `AppInstall.shouldPromptMove(...)`.
    /// - Returns: The `LaunchMode` to present, and whether `hasCompletedWelcome` should be persisted as `true` immediately
    ///   (true for existing users upgrading so they never see the welcome animation).
    public static func resolve(data: StoreData, shouldPromptMove: Bool) -> (mode: LaunchMode, markExistingUserCompleted: Bool) {
        if shouldPromptMove {
            return (.moveToApplications, false)
        }
        if data.hasCompletedWelcome {
            return (.idle, false)
        }
        if data.hasExistingUserData {
            return (.idle, true)
        }
        return (.welcome, false)
    }
}
