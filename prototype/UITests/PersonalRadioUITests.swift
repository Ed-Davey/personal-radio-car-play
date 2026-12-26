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
        XCTAssertFalse(app.buttons["radio.uitest.importFixtures"].exists)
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
    func testLocalPlaylistImportsReordersAndPersists() {
        let app = launch(playlistFixtures: true)
        let play = app.buttons["radio.playPause"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertFalse(play.isEnabled)

        let importFixtures = app.buttons["radio.uitest.importFixtures"]
        reveal(importFixtures, in: app)
        importFixtures.tap()
        let message = app.staticTexts["radio.playlist.message"]
        waitForLabel("Added 2 tracks.", on: message)
        let first = app.staticTexts["radio.playlist.title.0"]
        let second = app.staticTexts["radio.playlist.title.1"]
        reveal(first, in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        let firstTitle = first.label
        let secondTitle = second.label
        XCTAssertNotEqual(firstTitle, secondTitle)

        reveal(play, in: app)
        XCTAssertTrue(play.isEnabled)
        let empty = app.buttons["radio.uitest.importEmpty"]
        reveal(empty, in: app)
        empty.tap()
        waitForLabel("Added 0 tracks.", on: message)
        reveal(first, in: app)
        XCTAssertEqual(first.label, firstTitle)
        XCTAssertEqual(second.label, secondTitle)

        let invalid = app.buttons["radio.uitest.importInvalid"]
        reveal(invalid, in: app)
        invalid.tap()
        waitForLabel("Use a DRM-free MP3, M4A, WAV or AIFF file for Invalid.", on: message)
        reveal(first, in: app)
        XCTAssertEqual(first.label, firstTitle)
        XCTAssertEqual(second.label, secondTitle)

        let down = app.buttons["radio.playlist.moveDown.0"]
        reveal(down, in: app)
        down.tap()
        waitForLabel(secondTitle, on: first)
        waitForLabel(firstTitle, on: second)

        app.terminate()
        app.launch()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(play.isEnabled)
        reveal(first, in: app)
        waitForLabel(secondTitle, on: first)
        waitForLabel(firstTitle, on: second)

        let remove = app.buttons["radio.playlist.remove.0"]
        reveal(remove, in: app)
        remove.tap()
        waitForLabel(firstTitle, on: first)
        XCTAssertFalse(second.exists)

        app.terminate()
        app.launch()
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertTrue(play.isEnabled)
        reveal(first, in: app)
        waitForLabel(firstTitle, on: first)
        XCTAssertFalse(second.exists)
    }

    @MainActor
    private func waitForLabel(_ expected: String, on element: XCUIElement) {
        let predicate = NSPredicate(format: "exists == true AND label == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 20), .completed)
    }

    @MainActor
    private func launch(playlistFixtures: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitest-session=\(UUID().uuidString)"]
        if playlistFixtures { app.launchArguments.append("--uitest-playlist-fixtures") }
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
        for _ in 0..<6 where !element.isHittable { app.swipeDown() }
        XCTAssertTrue(element.isHittable, "Expected visible control: \(element)")
    }
}
