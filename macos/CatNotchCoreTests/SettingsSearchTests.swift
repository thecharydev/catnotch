import Testing
@testable import CatNotchCore

private let items = [
    SettingsItem(page: "General", group: "App", title: "Quit CatNotch", keywords: "login"),
    SettingsItem(page: "General", group: "Startup", title: "Open at login"),
    SettingsItem(page: "General", group: "Startup", title: "Login window"),
    SettingsItem(page: "Appearance", group: "Theme", title: "Flavour", keywords: "frappé mocha"),
]

@Test func settingsSearchPutsTitlesBeforeKeywords() {
    #expect(SettingsSearch.results("login", in: items).map(\.title) == ["Login window", "Open at login", "Quit CatNotch"])
}

@Test func settingsSearchNeedsEveryWordAndIgnoresCaseAndAccents() {
    #expect(SettingsSearch.results(" STARTUP open ", in: items).map(\.title) == ["Open at login"])
    #expect(SettingsSearch.results("frappe", in: items).map(\.title) == ["Flavour"])
    #expect(SettingsSearch.results("login mocha", in: items).isEmpty)
    #expect(SettingsSearch.results("  ", in: items).isEmpty)
}

@Test func aSettingSaysWhereItIs() {
    #expect(items[1].path == "General → Startup")
    #expect(SettingsItem(page: "General", title: "General").path == "General")
}
