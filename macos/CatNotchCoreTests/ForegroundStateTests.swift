import Testing
import CoreGraphics
@testable import CatNotchCore

private let main = DisplayBounds(id: 1, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080))
private let side = DisplayBounds(id: 2, bounds: CGRect(x: 1920, y: 0, width: 1920, height: 1080))

private func state(_ windows: [WindowInfo], pid: Int32 = 10, bundle: String = "com.example.app") -> ForegroundState {
    ForegroundState.detect(pid: pid, bundle: bundle, windows: windows, displays: [main, side], mainDisplay: 1)
}

@Suite(.tags(.unit, .keyboardFocus))
struct ForegroundStateUnitTests {

@Test func windowCoveringDisplayIsFullscreen() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: main.bounds)])
    #expect(s.fullscreen && s.display == 1)
}

@Test func fullscreenOnSecondDisplayIsReportedThere() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: side.bounds)])
    #expect(s.fullscreen && s.display == 2 && s.fullscreenDisplays == [2])
}

@Test func maximisedWindowBelowMenuBarIsNotFullscreen() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 0, y: 25, width: 1920, height: 1055))])
    #expect(!s.fullscreen)
}

@Test func smallWindowIsNotFullscreenAndPicksDisplayByOverlap() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 2000, y: 100, width: 800, height: 600))])
    #expect(!s.fullscreen && s.display == 2)
}

@Test func nonZeroLayersAreIgnoredWhileOtherAppsFullscreenIsKept() {
    // Issue #71: a non-frontmost app filling a display (e.g. Safari on display B while Slack is active on A) still hides that display.
    let s = state([WindowInfo(pid: 99, layer: 0, bounds: side.bounds),
                   WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 100, y: 100, width: 800, height: 600))])
    #expect(s.fullscreen && s.fullscreenDisplays == [2] && s.display == 1)
    #expect(s.hides(display: 2))
    #expect(!s.hides(display: 1))
    #expect(!state([WindowInfo(pid: 10, layer: 25, bounds: main.bounds)]).fullscreen)
}

@Test func multipleDisplaysFullscreenSimultaneously() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: main.bounds),
                   WindowInfo(pid: 99, layer: 0, bounds: side.bounds)])
    #expect(s.fullscreen && s.fullscreenDisplays == [1, 2])
    #expect(s.hides(display: 1))
    #expect(s.hides(display: 2))
}

@Test func separateAppsTiledOnSameDisplayDoNotCountAsFullscreen() {
    let left = WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 0, y: 0, width: 960, height: 1080))
    let right = WindowInfo(pid: 20, layer: 0, bounds: CGRect(x: 960, y: 0, width: 960, height: 1080))
    let s = state([left, right])
    #expect(!s.fullscreen && s.fullscreenDisplays.isEmpty)
}

@Test func detectFullscreenDisplaysIgnoresSpecifiedPIDAndTracksRemainingDisplays() {
    let windows = [
        WindowInfo(pid: 500, layer: 0, bounds: main.bounds), // CatNotch / ignored PID
        WindowInfo(pid: 99, layer: 0, bounds: side.bounds),  // Safari fullscreen on display 2
    ]
    let displays = ForegroundState.detectFullscreenDisplays(windows: windows, displays: [main, side], ignoringPID: 500)
    #expect(displays == [2])
}

@Test func catNotchFrontmostRecomputeClearsExitedDisplayButKeepsOtherFullscreen() {
    // Initially both displays fullscreen (display 1 exited when CatNotch became frontmost).
    let windowsAfterExit = [WindowInfo(pid: 99, layer: 0, bounds: side.bounds)]
    let updated = ForegroundState.detectFullscreenDisplays(windows: windowsAfterExit, displays: [main, side], ignoringPID: 500)
    #expect(updated == [2])
    let s = ForegroundState(fullscreenDisplays: updated, display: 1, bundle: "com.apple.Safari")
    #expect(!s.hides(display: 1))
    #expect(s.hides(display: 2))
}

@Test func noWindowsFallsBackToMainDisplay() {
    let s = state([])
    #expect(!s.fullscreen && s.display == 1)
}

@Test func hidesOnlyTheFullscreenDisplay() {
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: side.bounds)])
    #expect(s.hides(display: 2))
    #expect(!s.hides(display: 1))
}

@Test func windowedAppHidesNothing() {
    #expect(!state([]).hides(display: 1))
}

// Ported from main/fullscreen.test.ts
@Test(arguments: ["com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable"])
func terminalsCountAnyCase(bundle: String) {
    #expect(state([], bundle: bundle).isTerminalInFront(for: .cli))
}

@Test(arguments: ["com.google.Chrome", "com.apple.Safari", "com.microsoft.VSCode", ""])
func nonTerminals(bundle: String) {
    #expect(!state([], bundle: bundle).isTerminalInFront(for: .cli))
}

@Test func terminalAppliesToCliAndUnknownNeverVscode() {
    let s = state([], bundle: "com.apple.Terminal")
    #expect(s.isTerminalInFront(for: .cli))
    #expect(s.isTerminalInFront(for: .unknown))
    #expect(!s.isTerminalInFront(for: .vscode))
}

@Test func aTerminalInFrontIsSkippedForTheCliButNeverForVSCode() {
    #expect(ForegroundState.isTerminalInFront(bundle: "com.apple.Terminal", for: .cli))
    #expect(ForegroundState.isTerminalInFront(bundle: "com.mitchellh.ghostty", for: .unknown))
    #expect(!ForegroundState.isTerminalInFront(bundle: "com.apple.Terminal", for: .vscode))
    // A Codex desktop session's own prompt is in the Codex app; a Codex CLI one is in its terminal.
    #expect(ForegroundState.isTerminalInFront(bundle: "com.openai.codex", for: .codex))
    #expect(!ForegroundState.isTerminalInFront(bundle: "com.apple.Terminal", for: .codex))
    #expect(ForegroundState.isTerminalInFront(bundle: "com.apple.Terminal", for: .codexCLI))
    #expect(!ForegroundState.isTerminalInFront(bundle: "com.apple.Safari", for: .cli))
}

@Test func notchedDisplayFullscreenStartsBelowTheNotch() {
    let notched = DisplayBounds(id: 1, bounds: CGRect(x: 0, y: 0, width: 1470, height: 956), topInset: 32)
    func detect(_ r: CGRect) -> Bool { ForegroundState.detect(pid: 10, bundle: "", windows: [WindowInfo(pid: 10, layer: 0, bounds: r)], displays: [notched], mainDisplay: 1).fullscreen }
    #expect(detect(CGRect(x: 0, y: 33, width: 1470, height: 923))) // Brave fullscreen, measured
    #expect(!detect(CGRect(x: 0, y: 33, width: 1470, height: 857))) // maximised, Dock showing
    #expect(!detect(CGRect(x: 0, y: 34, width: 1470, height: 856)))
}

@Test func windowSplitIntoTabBarAndContentIsFullscreen() {
    // Ghostty in fullscreen: a tab bar window and a content window, neither reaching both edges (issue #49).
    let s = state([WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 0, y: 0, width: 1920, height: 40)),
                   WindowInfo(pid: 10, layer: 0, bounds: CGRect(x: 0, y: 40, width: 1920, height: 1040))])
    #expect(s.fullscreen && s.display == 1)
}

@Test func antigravitySourceFollowsTerminalBundleRule() {
    #expect(ForegroundState.isTerminalInFront(bundle: "com.apple.Terminal", for: .antigravity))
    #expect(!ForegroundState.isTerminalInFront(bundle: "com.google.Chrome", for: .antigravity))
}

@Test func emptyDisplaysArrayFallsBackToMainDisplayAndNotFullscreen() {
    let s = ForegroundState.detect(
        pid: 10,
        bundle: "com.example.app",
        windows: [WindowInfo(pid: 10, layer: 0, bounds: main.bounds)],
        displays: [],
        mainDisplay: 42
    )
    #expect(!s.fullscreen)
    #expect(s.display == 42)
}
}
