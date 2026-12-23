import Testing

extension Tag {
    // Test categories
    @Tag static var unit: Self
    @Tag static var integration: Self
    @Tag static var regression: Self
    @Tag static var visual: Self
    @Tag static var performance: Self
    @Tag static var smoke: Self

    // Feature areas
    @Tag static var notchLifecycle: Self
    @Tag static var keyboardFocus: Self
    @Tag static var multiDisplay: Self
    @Tag static var aiAgents: Self
    @Tag static var subagents: Self
    @Tag static var filesScreenshots: Self
    @Tag static var media: Self
    @Tag static var focusTasks: Self
    @Tag static var calendarReminders: Self
    @Tag static var companionAppearance: Self
    @Tag static var settingsPersistence: Self
    @Tag static var onboarding: Self
    @Tag static var updatesInstall: Self
    @Tag static var systemIntegrations: Self
    @Tag static var animations: Self
}
