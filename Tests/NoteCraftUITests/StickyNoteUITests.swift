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
    changeSetting(app, "Apple Pencil only")

    app.buttons["Shapes"].tap()
    app.buttons["Shape: Freehand"].tap()
    XCTAssertTrue(app.buttons["Sticky note"].waitForExistence(timeout: 5))
    app.buttons["Sticky note"].tap()
    canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap()
    XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
    XCTAssertEqual(canvas.value as? String, "0 strokes")

    // Pen and highlighter on the note: both stay visible on its paper and go away when it is folded.
    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
      canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }
    app.buttons["Pen"].tap()
    point(0.2, 0.26).press(forDuration: 0.05, thenDragTo: point(0.38, 0.27))
    app.buttons["Highlighter"].tap()
    point(0.2, 0.32).press(forDuration: 0.05, thenDragTo: point(0.38, 0.32))
    let two = NSPredicate(format: "value == '2 strokes'")
    XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: two, evaluatedWith: canvas)], timeout: 10), .completed)
    keep("sticky-note-open")
    app.buttons["Lasso"].tap()
    point(0.3 + 100.0 / 595 - 0.015, 0.3 - 100.0 / 842 + 0.012).tap()
    sleep(1)
    keep("sticky-note-folded")
  }
  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
