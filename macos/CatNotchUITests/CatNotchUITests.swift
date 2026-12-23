import Foundation
import XCTest

@MainActor
final class CatNotchUITests: XCTestCase {
    private var tempStoreDir: URL!
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false

        tempStoreDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("catnotch-uitest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempStoreDir, withIntermediateDirectories: true)

        app = XCUIApplication()
        app.launchArguments = ["--uitesting"]
        app.launchEnvironment["CATNOTCH_STORE_DIR"] = tempStoreDir.path
    }

    override func tearDownWithError() throws {
        if let app, app.state != .notRunning {
            app.terminate()
        }
        if let tempStoreDir {
            try? FileManager.default.removeItem(at: tempStoreDir)
        }
        app = nil
        tempStoreDir = nil
        try super.tearDownWithError()
    }

    func testAppLaunchesAndStaysResponsive() {
        app.launch()

        let launched = app.wait(for: .runningBackground, timeout: 10) || app.wait(for: .runningForeground, timeout: 2)
        XCTAssertTrue(launched, "CatNotch should reach runningBackground or runningForeground (LSUIElement = YES).")

        // Verify the app remains alive and responsive over a 2-second window.
        Thread.sleep(forTimeInterval: 2.0)
        XCTAssertTrue(
            app.state == .runningBackground || app.state == .runningForeground,
            "CatNotch crashed or exited unexpectedly; state=\(app.state.rawValue)"
        )

        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "CatNotch should terminate cleanly.")
    }

    func testOpenSettingsWindowViaShortcutOrMenu() {
        app.launch()
        let launched = app.wait(for: .runningBackground, timeout: 10) || app.wait(for: .runningForeground, timeout: 2)
        XCTAssertTrue(launched, "CatNotch should launch before opening Settings.")

        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), "Activating CatNotch should bring it to foreground.")

        app.typeKey(",", modifierFlags: .command)

        let settingsWindow = app.windows["CatNotch Settings"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5), "Settings window should open on Cmd+,")

        // Verify expected Settings sidebar sections render.
        XCTAssertTrue(settingsWindow.staticTexts["General"].waitForExistence(timeout: 3), "General section should be visible.")
        XCTAssertTrue(settingsWindow.staticTexts["Appearance"].exists, "Appearance section should be visible.")
        XCTAssertTrue(settingsWindow.staticTexts["Companion"].exists, "Companion section should be visible.")

        // Close Settings via Cmd+W and verify it closes cleanly.
        app.typeKey("w", modifierFlags: .command)
        XCTAssertFalse(settingsWindow.exists, "Settings window should close on Cmd+W.")
    }
}
