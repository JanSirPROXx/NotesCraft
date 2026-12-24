import XCTest

// `--ui-test-audio` makes the recording a generated tone: no microphone is used on the simulator.
final class RecordingUITests: XCTestCase {
  @MainActor private func openNotebook(_ app: XCUIApplication) -> XCUIElement {
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    changeSetting(app, "Apple Pencil only")
    return canvas
  }

  @MainActor private func drag(
    _ canvas: XCUIElement, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double
  ) {
    canvas.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)).press(
      forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1)))
  }

  @MainActor private func sleepBriefly() {
    Thread.sleep(forTimeInterval: 0.8)
  }

  // Records while writing, stops, finds the recording in the list and plays it.
  @MainActor func testRecordingRunsStopsAndPlaysFromTheList() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input", "--ui-test-audio", "-appearanceMode", "dark"]
    launchWithFreshStorage(app)
    // The first recording asks for the microphone; the answer is yes.
    addUIInterruptionMonitor(withDescription: "Microphone") { alert in
      for label in ["OK", "Allow"] where alert.buttons[label].exists {
        alert.buttons[label].tap()
        return true
      }
      return false
    }
    let canvas = openNotebook(app)

    let button = app.buttons["recordingButton"]
    XCTAssertTrue(button.waitForExistence(timeout: 10), "The microphone is in the top bar")
    button.tap()
    // The system asks for the microphone on the first recording. The alert belongs to SpringBoard, not
    // to the app, so it is answered there; a later tap would also answer it through the monitor.
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    if springboard.alerts.firstMatch.waitForExistence(timeout: 5) {
      for label in ["OK", "Allow"] where springboard.alerts.firstMatch.buttons[label].exists {
        springboard.alerts.firstMatch.buttons[label].tap()
        break
      }
    }

    let pill = app.descendants(matching: .any)["recordingPill"].firstMatch
    XCTAssertTrue(pill.waitForExistence(timeout: 15), "The pill shows that it records")
    let notice = app.buttons["recordingNoticeOK"].firstMatch
    if notice.waitForExistence(timeout: 2) { notice.tap() }

    // Writing goes on while it records.
    drag(canvas, 0.25, 0.3, 0.5, 0.3)
    let elapsed = app.descendants(matching: .any)["recordingElapsed"].firstMatch
    let moved = NSPredicate(format: "label != %@", "00:00")
    let started = expectation(for: moved, evaluatedWith: elapsed)
    wait(for: [started], timeout: 20)

    app.buttons["recordingStop"].tap()
    XCTAssertTrue(pill.waitForNonExistence(timeout: 15), "The pill goes away when it stops")

    button.press(forDuration: 1.0)
    let menuItem = app.buttons["Recordings"].firstMatch
    XCTAssertTrue(menuItem.waitForExistence(timeout: 5))
    menuItem.tap()

    let row = app.descendants(matching: .any)["recordingRow"].firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10), "The recording is listed")
    let list = XCUIScreen.main.screenshot()
    let listShot = XCTAttachment(screenshot: list)
    listShot.name = "Recordings list (dark)"
    listShot.lifetime = .keepAlways
    add(listShot)
    row.tap()
    // Playing starts over the page: the list closes and the bar comes up with Pause.
    XCTAssertTrue(app.buttons["playbackClose"].waitForExistence(timeout: 10), "The playback bar opens")
    XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5), "Playing shows Pause")
    XCTAssertTrue(app.buttons["playbackFollow"].exists, "The follow switch is in the bar")
    sleepBriefly()
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "Page with playback bar"
    shot.lifetime = .keepAlways
    add(shot)
    app.buttons["playbackClose"].tap()
    XCTAssertTrue(app.buttons["playbackClose"].waitForNonExistence(timeout: 5))
  }
}
