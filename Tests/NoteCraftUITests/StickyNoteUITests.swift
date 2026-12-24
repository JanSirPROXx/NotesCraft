import XCTest

final class StickyNoteUITests: XCTestCase {
  // A sticky note is placed from the shapes palette with one tap on the page; the note is an edit,
  // so Undo becomes available. Folding and opening are taps on the note's own corner and marker.
  @MainActor func testPlacingAStickyNoteOnThePage() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-storage=StickyNote-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))

    app.buttons["Shapes"].tap()
    app.buttons["Shape: Freehand"].tap()
    XCTAssertTrue(app.buttons["Sticky note"].waitForExistence(timeout: 5))
    app.buttons["Sticky note"].tap()
    canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
    XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
    XCTAssertEqual(canvas.value as? String, "0 strokes")
  }
}
