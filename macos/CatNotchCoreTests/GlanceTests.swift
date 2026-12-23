import Foundation
import Testing
@testable import CatNotchCore

// MARK: headphones (from useHeadphones.ts)

@Suite(.tags(.unit, .systemIntegrations))
struct GlanceUnitTests {

@Test(arguments: [("Headphones (WH-1000XM4)", "WH-1000XM4"), ("AirPods Pro", "AirPods Pro"), ("Sam's Buds Hands-Free", "Sam's Buds Hands-Free")])
func headphoneNameIsTidied(label: String, name: String) {
    #expect(Headphones.name(of: label) == name)
}

@Test func headphoneNameDropsHandsFreeSuffixInsideBrackets() {
    #expect(Headphones.name(of: "Headset (WH-1000XM4 Hands-Free)") == "WH-1000XM4")
}

@Test func onlyWornOutputsCount() {
    #expect(Headphones.isWorn("AirPods Pro"))
    #expect(Headphones.isWorn("WF-1000XM5"))
    #expect(!Headphones.isWorn("MacBook Pro Speakers"))
    #expect(!Headphones.isWorn("LG UltraFine Display Audio"))
}

@Test func arrivalIsTheNewWornOutputOnly() {
    let before = ["speakers": "MacBook Pro Speakers"]
    // Already plugged in at launch is not news; a new speaker is not worn.
    #expect(Headphones.arrival(before: before, now: before) == nil)
    #expect(Headphones.arrival(before: before, now: before.merging(["tv": "Samsung TV"]) { $1 }) == nil)
    #expect(Headphones.arrival(before: before, now: before.merging(["a": "AirPods Pro"]) { $1 }) == "AirPods Pro")
}

// MARK: most used apps

@Test func topAppsAreRankedByLaunchCount() {
    let counts = ["/A/Mail.app": 3, "/A/Safari.app": 90, "/A/Never.app": 0, "/A/Notes.app": 12]
    #expect(TopApps.rank(counts, excluding: nil, limit: 2) == ["/A/Safari.app", "/A/Notes.app"])
}

@Test func topAppsLeaveOutNeverLaunchedAndSelf() {
    let counts = ["/A/Me.app": 99, "/A/Mail.app": 1, "/A/Never.app": 0]
    #expect(TopApps.rank(counts, excluding: "/A/Me.app", limit: 12) == ["/A/Mail.app"])
}

@Test func topAppsBreakTiesByPathSoTheOrderIsStable() {
    #expect(TopApps.rank(["/A/B.app": 5, "/A/A.app": 5], excluding: nil, limit: 2) == ["/A/A.app", "/A/B.app"])
}

@Test func mdlsOutputIsReadInTheOrderAsked() {
    #expect(TopApps.counts(paths: ["/a", "/b", "/c"], mdls: "4\u{0}0\u{0}x") == ["/a": 4, "/b": 0, "/c": 0])
    #expect(TopApps.counts(paths: ["/a", "/b"], mdls: "") == ["/a": 0, "/b": 0])
}

@Test func mdlsCountsSurviveAPathListedTwice() {
    #expect(TopApps.counts(paths: ["/a", "/a"], mdls: "4\u{0}2") == ["/a": 4])
}

@Test func topAppsZeroLimitAndEmptyHeadphoneName() {
    #expect(TopApps.rank(["/A/Safari.app": 10], excluding: nil, limit: 0).isEmpty)
    #expect(Headphones.name(of: "") == "")
}
}
