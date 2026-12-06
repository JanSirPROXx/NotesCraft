import XCTest

final class InkReplayUITests: XCTestCase {
  @MainActor func testPlaybackAndScrubbingLeaveTheNotebookIntact() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-dense-notebook",
      "--ui-test-storage=InkReplay-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    app.buttons["New"].tap()
    app.buttons["Notebook"].tap()
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()

    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 15))
    let savedInk = canvas.value as? String
    app.buttons["More"].tap()
    app.buttons["inkReplayMenu"].tap()
    let slider = app.sliders["inkReplayPosition"]
    XCTAssertTrue(slider.waitForExistence(timeout: 10))
    let beginning = slider.value as? String
    slider.adjust(toNormalizedSliderPosition: 0.35)
    XCTAssertNotEqual(slider.value as? String, beginning)

    let playback = app.buttons["inkReplayPlayPause"]
    playback.tap()
    XCTAssertEqual(playback.label, "Pause replay")
    playback.tap()
    XCTAssertEqual(playback.label, "Play replay")
    app.buttons["Done"].tap()
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    XCTAssertEqual(canvas.value as? String, savedInk)
  }
}
