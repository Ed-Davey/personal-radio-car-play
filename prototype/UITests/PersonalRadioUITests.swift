import Foundation
import XCTest

final class PersonalRadioUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testEmptyLocalPlaylistCanImportButCannotPlay() {
        let app = launch()
        let play = app.buttons["radio.playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertFalse(play.isEnabled)
        let importButton = app.buttons["Import music files"]
        reveal(importButton, in: app)
        XCTAssertTrue(importButton.isEnabled)
        XCTAssertTrue(app.staticTexts["Add DRM-free audio files to start a session."].exists)
    }

    @MainActor
    func testSampleDemoEnablesPlaybackAndShowsScenarioControls() {
        let app = launch()
        selectSource("Sample demo", in: app)
        let scenario = app.descendants(matching: .any)["radio.scenario"].firstMatch
        reveal(scenario, in: app)
        XCTAssertTrue(app.switches["Hourly news"].exists)
        XCTAssertTrue(app.switches["Cornwall roadworks"].exists)
        for _ in 0..<4 where !app.buttons["radio.playPause"].isHittable {
            app.swipeDown()
        }
        let play = app.buttons["radio.playPause"]
        XCTAssertTrue(play.isHittable)
        XCTAssertTrue(play.isEnabled)
    }

    @MainActor
    func testSpotifyRejectsInvalidPlaylistLinkOffline() {
        let app = launch()
        selectSource("Spotify", in: app)
        let link = app.textFields["Spotify playlist link or URI"]
        reveal(link, in: app)
        link.tap()
        link.typeText("invalid")
        let save = app.buttons["Save playlist"]
        reveal(save, in: app)
        XCTAssertTrue(save.isEnabled)
        save.tap()
        let error = app.staticTexts["Copy a playlist link from Spotify or enter a Spotify playlist URI."]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Saved playlists"].exists)
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-session=\(UUID().uuidString)"]
        app.launch()
        return app
    }

    @MainActor
    private func selectSource(_ name: String, in app: XCUIApplication) {
        let picker = app.descendants(matching: .any)["radio.source"].firstMatch
        reveal(picker, in: app)
        picker.tap()
        let option = app.buttons[name].firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<4 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Expected visible control: \(element)")
    }
}
