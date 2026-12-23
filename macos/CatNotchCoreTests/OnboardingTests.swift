import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .onboarding))
struct OnboardingUnitTests {

@Test func onboardingDefaultFeaturesMatchSpec() {
    let defaults = OnboardingFeature.defaultSelection
    #expect(defaults.contains(.aiAgents))
    #expect(defaults.contains(.files))
    #expect(!defaults.contains(.focus))
    #expect(defaults.contains(.calendar))
    #expect(defaults.contains(.media))
}

@Test func onboardingSkipsAIUsageWhenAIAgentsDeselected() {
    var draft = OnboardingDraft()
    #expect(draft.steps == [.features, .aiUsage, .appearance, .complete])
    #expect(draft.nextStep(after: .features) == .aiUsage)

    draft.features.remove(.aiAgents)
    #expect(draft.steps == [.features, .appearance, .complete])
    #expect(draft.nextStep(after: .features) == .appearance)
    #expect(draft.previousStep(before: .appearance) == .features)
}

@Test func onboardingRecommendedDefaultsUseBlackFirstRimAndCatppuccin() {
    let draft = OnboardingDraft.recommended(detectedProviders: [.claude, .codex])
    #expect(draft.style == .black)
    #expect(draft.companion == .catppuccin)
    #expect(draft.rimAccent == Flavor.mocha.accents.first?.hex)
    #expect(draft.hookApps.isEmpty)
    #expect(draft.usageProviders == [.claude, .codex])
}

@Test func onboardingApplyPersistsSelectionsWithoutConsentOrHooks() {
    var data = StoreData()
    var draft = OnboardingDraft.recommended(detectedProviders: [.claude])
    draft.features.insert(.focus)
    draft.features.remove(.media)
    draft.style = .glass
    draft.flavor = .macchiato
    draft.companion = .ghost

    draft.apply(to: &data)

    #expect(data.hasCompletedWelcome == true)
    #expect(data.showClaude == true)
    #expect(data.showFiles == true)
    #expect(data.showDesk == true)
    #expect(data.showCalendar == true)
    #expect(data.showMusic == false)
    #expect(data.showAiUsage == true)
    #expect(data.showsUsage(.claude) == true)
    #expect(data.showsUsage(.codex) == false)
    #expect(data.showsUsage(.antigravity) == false)
    #expect(data.notchStyle == .glass)
    #expect(data.notchFlavor == .macchiato)
    #expect(data.avatar == .ghost)
    // Never automatically grant consent or install hooks
    #expect(data.aiConsent == nil)
    #expect(data.claudeHooks == ClaudeHooksSetting())
}

@Test func onboardingAllowsDeselectingAllProviders() {
    var data = StoreData()
    var draft = OnboardingDraft.recommended(detectedProviders: [.claude])
    draft.usageProviders.removeAll()
    draft.apply(to: &data)

    #expect(data.showClaude == true)
    #expect(data.showAiUsage == false)
    for provider in LimitsProvider.allCases {
        #expect(data.showsUsage(provider) == false)
    }
}

@Test func onboardingRerunInitializesFromStoreAndPreservesWhenSkipped() {
    var data = StoreData()
    data.showClaude = false
    data.showDesk = true
    data.showCalendar = false
    data.showAiUsage = true
    data.setShowsUsage(.claude, false)
    data.setShowsUsage(.codex, true)
    data.notchStyle = .transparent
    data.avatar = .alien

    let draft = OnboardingDraft.fromStore(data)
    #expect(draft.features.contains(.aiAgents))
    #expect(draft.keepSessionsOff == true)
    #expect(draft.features.contains(.focus))
    #expect(!draft.features.contains(.calendar))
    #expect(draft.usageProviders.contains(.codex))
    #expect(!draft.usageProviders.contains(.claude))
    #expect(draft.style == .transparent)
    #expect(draft.companion == .alien)

    var updated = data
    draft.apply(to: &updated)
    #expect(updated.showClaude == false)
    #expect(updated.showAiUsage == true)
}

@Test func aiProviderDetectionFindsConfiguredProvidersInTempHome() throws {
    let fm = FileManager.default
    let tempHome = fm.temporaryDirectory.appendingPathComponent("catnotch-detect-\(UUID().uuidString)", isDirectory: true)
    let appsDir = tempHome.appendingPathComponent("Apps", isDirectory: true)
    defer { try? fm.removeItem(at: tempHome) }

    try fm.createDirectory(at: tempHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: tempHome.appendingPathComponent(".claude/.credentials.json"))

    try fm.createDirectory(at: tempHome.appendingPathComponent(".codex"), withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: tempHome.appendingPathComponent(".codex/auth.json"))

    try fm.createDirectory(at: appsDir.appendingPathComponent("Antigravity.app"), withIntermediateDirectories: true)

    let detected = AIProviderDetection.detectInstalled(homeDirectory: tempHome, applicationDirectories: [appsDir])
    #expect(detected == Set([.claude, .codex, .antigravity]))

    let emptyHome = fm.temporaryDirectory.appendingPathComponent("catnotch-empty-\(UUID().uuidString)", isDirectory: true)
    let emptyDetected = AIProviderDetection.detectInstalled(homeDirectory: emptyHome, applicationDirectories: [emptyHome])
    #expect(emptyDetected.isEmpty)
}

@Test func onboardingHookAppsRoundTripPreservesExistingHooksAndNeverMutatesWithoutConsent() {
    var data = StoreData()
    data.claudeHooks.enabled = true
    data.claudeHooks.codex = true
    data.claudeHooks.antigravity = false

    let rerunDraft = OnboardingDraft.fromStore(data)
    #expect(rerunDraft.hookApps == [.claude, .codex])

    // Applying a draft to StoreData never silently modifies claudeHooks or aiConsent.
    var modifiedDraft = rerunDraft
    modifiedDraft.hookApps = [.antigravity]
    modifiedDraft.apply(to: &data)
    #expect(data.claudeHooks.enabled == true)
    #expect(data.claudeHooks.codex == true)
    #expect(data.claudeHooks.antigravity == false)
    #expect(data.aiConsent == nil)

    // Each AIApp maps to its corresponding LimitsProvider.
    #expect(AIApp.claude.limitsProvider == .claude)
    #expect(AIApp.antigravity.limitsProvider == .antigravity)
    #expect(AIApp.codex.limitsProvider == .codex)
}

@Test func stepNavigationReturnsNilAtBoundaries() {
    let draft = OnboardingDraft()
    #expect(draft.previousStep(before: .features) == nil)
    #expect(draft.nextStep(after: .complete) == nil)
}
}
