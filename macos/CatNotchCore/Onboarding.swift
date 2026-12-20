import Foundation

/// Features configurable during notch-native onboarding.
/// Only features with genuine visibility toggles in `StoreData` are included.
public enum OnboardingFeature: String, CaseIterable, Identifiable, Sendable {
    case aiAgents
    case files
    case focus
    case calendar
    case media

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .aiAgents: "AI Agents"
        case .files: "Files"
        case .focus: "Focus"
        case .calendar: "Calendar"
        case .media: "Media"
        }
    }

    public var symbol: String {
        switch self {
        case .aiAgents: "terminal"
        case .files: "folder"
        case .focus: "timer"
        case .calendar: "calendar"
        case .media: "music.note"
        }
    }

    public var defaultEnabled: Bool {
        switch self {
        case .aiAgents, .files, .calendar, .media: true
        case .focus: false
        }
    }

    public static let defaultSelection: Set<OnboardingFeature> = Set(allCases.filter(\.defaultEnabled))
}

extension AIApp {
    /// Matching usage provider for detection display.
    public var limitsProvider: LimitsProvider {
        switch self {
        case .claude: .claude
        case .antigravity: .antigravity
        case .codex: .codex
        }
    }
}

/// Steps inside the notch onboarding flow after the first-launch welcome animation.
public enum OnboardingStep: Int, CaseIterable, Equatable, Sendable {
    case features
    case aiUsage
    case appearance
    case complete
}

/// Silent local detection of supported AI providers without triggering Keychain or permission prompts.
public enum AIProviderDetection {
    /// Returns installed/configured providers detected in `homeDirectory` and `applicationDirectories`.
    public static func detectInstalled(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        applicationDirectories: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
    ) -> Set<LimitsProvider> {
        let fm = FileManager.default
        var found = Set<LimitsProvider>()

        let claudeConfig = homeDirectory.appendingPathComponent(".claude", isDirectory: true)
        let claudeCreds = claudeConfig.appendingPathComponent(".credentials.json")
        if fm.fileExists(atPath: claudeCreds.path) || fm.fileExists(atPath: claudeConfig.path) {
            found.insert(.claude)
        }

        let codexDir = homeDirectory.appendingPathComponent(".codex", isDirectory: true)
        let codexAuth = codexDir.appendingPathComponent("auth.json")
        if fm.fileExists(atPath: codexAuth.path) || fm.fileExists(atPath: codexDir.path) {
            found.insert(.codex)
        }

        let antigravityData = homeDirectory.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let hasAntigravityApp = applicationDirectories.contains { dir in
            fm.fileExists(atPath: dir.appendingPathComponent("Antigravity.app").path)
        }
        if fm.fileExists(atPath: antigravityData.path) || hasAntigravityApp {
            found.insert(.antigravity)
        }

        return found
    }
}

/// Temporary, uncommitted onboarding configuration used for live previews and step navigation.
public struct OnboardingDraft: Equatable, Sendable {
    public var features: Set<OnboardingFeature>
    public var usageProviders: Set<LimitsProvider>
    public var hookApps: Set<AIApp>
    public var style: NotchStyle
    public var flavor: Flavor
    public var rimAccent: UInt32?
    public var customFill: UInt32?
    public var opacity: Double
    public var companion: CompanionCharacter
    public var catAccent: String?
    public var pendingPhotoURL: URL?
    public var keepSessionsOff: Bool

    public init(
        features: Set<OnboardingFeature> = OnboardingFeature.defaultSelection,
        usageProviders: Set<LimitsProvider> = [],
        hookApps: Set<AIApp> = [],
        style: NotchStyle = .black,
        flavor: Flavor = .mocha,
        rimAccent: UInt32? = Flavor.mocha.accents.first?.hex,
        customFill: UInt32? = nil,
        opacity: Double = NotchTint.defaultOpacity,
        companion: CompanionCharacter = .catppuccin,
        catAccent: String? = nil,
        pendingPhotoURL: URL? = nil,
        keepSessionsOff: Bool = false
    ) {
        self.features = features
        self.usageProviders = usageProviders
        self.hookApps = hookApps
        self.style = style
        self.flavor = flavor
        self.rimAccent = rimAccent
        self.customFill = customFill
        self.opacity = opacity
        self.companion = companion
        self.catAccent = catAccent
        self.pendingPhotoURL = pendingPhotoURL
        self.keepSessionsOff = keepSessionsOff
    }

    /// Layout size for each onboarding step inside the expanded notch.
    public static func contentSize(for step: OnboardingStep, style: NotchStyle) -> CGSize {
        switch step {
        case .features: CGSize(width: 392, height: 148)
        case .aiUsage: CGSize(width: 400, height: 210)
        case .appearance: CGSize(width: 456, height: style == .black ? 196 : 222)
        case .complete: CGSize(width: 260, height: 112)
        }
    }

    /// Accent hex colour for the currently previewed companion and flavour.
    public var accentHex: UInt32 {
        let character: CompanionCharacter = companion == .photo ? .catppuccin : companion
        return character.accent(flavor: flavor, coat: catAccent.map(flavor.accent(named:)))
    }

    /// Recommended fresh-install defaults with auto-detected AI usage providers.
    public static func recommended(detectedProviders: Set<LimitsProvider>) -> OnboardingDraft {
        OnboardingDraft(
            features: OnboardingFeature.defaultSelection,
            usageProviders: detectedProviders,
            hookApps: [],
            style: .black,
            flavor: .mocha,
            rimAccent: Flavor.mocha.accents.first?.hex,
            opacity: NotchTint.defaultOpacity,
            companion: .catppuccin,
            catAccent: nil
        )
    }

    /// Initializes temporary state from existing persisted preferences when rerunning Quick Setup.
    public static func fromStore(_ data: StoreData) -> OnboardingDraft {
        var selectedFeatures = Set<OnboardingFeature>()
        if data.showClaude || data.showAiUsage { selectedFeatures.insert(.aiAgents) }
        if data.showFiles { selectedFeatures.insert(.files) }
        if data.showDesk { selectedFeatures.insert(.focus) }
        if data.showCalendar { selectedFeatures.insert(.calendar) }
        if data.showMusic { selectedFeatures.insert(.media) }

        let enabledProviders: Set<LimitsProvider> = data.showAiUsage
            ? Set(LimitsProvider.allCases.filter { data.showsUsage($0) })
            : []

        var existingHooks = Set<AIApp>()
        if data.claudeHooks.enabled { existingHooks.insert(.claude) }
        if data.claudeHooks.antigravity { existingHooks.insert(.antigravity) }
        if data.claudeHooks.codex { existingHooks.insert(.codex) }

        return OnboardingDraft(
            features: selectedFeatures,
            usageProviders: enabledProviders,
            hookApps: existingHooks,
            style: data.notchStyle,
            flavor: data.notchFlavor,
            rimAccent: data.notchAccent,
            customFill: data.notchColor,
            opacity: data.notchOpacity,
            companion: data.avatar,
            catAccent: data.catAccent,
            keepSessionsOff: !data.showClaude && data.showAiUsage
        )
    }

    /// Ordered visible steps for the current feature selection (omits AI usage when AI Agents is unselected).
    public var steps: [OnboardingStep] {
        if features.contains(.aiAgents) {
            return [.features, .aiUsage, .appearance, .complete]
        }
        return [.features, .appearance, .complete]
    }

    /// Applies the draft to `StoreData` without granting `aiConsent` or modifying `claudeHooks`.
    public func apply(to data: inout StoreData) {
        let aiOn = features.contains(.aiAgents)
        data.showClaude = aiOn && !keepSessionsOff
        data.showFiles = features.contains(.files)
        data.showDesk = features.contains(.focus)
        data.showCalendar = features.contains(.calendar)
        data.showMusic = features.contains(.media)

        if aiOn {
            data.showAiUsage = !usageProviders.isEmpty
            for provider in LimitsProvider.allCases {
                data.setShowsUsage(provider, usageProviders.contains(provider))
            }
        } else {
            data.showAiUsage = false
        }

        data.notchStyle = style
        data.notchFlavor = flavor
        data.notchColor = customFill
        data.notchAccent = rimAccent
        data.notchOpacity = opacity
        data.avatar = companion
        data.catAccent = catAccent
        data.hasCompletedWelcome = true
    }

    /// Next visible step after `current`, or nil if at the end.
    public func nextStep(after current: OnboardingStep) -> OnboardingStep? {
        guard let idx = steps.firstIndex(of: current), idx + 1 < steps.count else { return nil }
        return steps[idx + 1]
    }

    /// Previous visible step before `current`, or nil if at the beginning.
    public func previousStep(before current: OnboardingStep) -> OnboardingStep? {
        guard let idx = steps.firstIndex(of: current), idx > 0 else { return nil }
        return steps[idx - 1]
    }
}
