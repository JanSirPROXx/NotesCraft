import XCTest

// The laser pointer leaves nothing on the page, and the ruler is a switch in the Shapes bar.
final class LaserAndRulerUITests: XCTestCase {
  @MainActor private func openNotebook(_ app: XCUIApplication) -> XCUIElement {
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    chooseNew(app, "Notebook")
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    // The finger draws in these tests.
    changeSetting(app, "Apple Pencil only")
    return canvas
  }

  @MainActor private func drag(
    _ canvas: XCUIElement, _ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double
  ) {
    canvas.coordinate(withNormalizedOffset: CGVector(dx: x0, dy: y0)).press(
      forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: x1, dy: y1)))
  }

  @MainActor func testTheLaserPointerWritesNoStroke() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    let canvas = openNotebook(app)
    XCTAssertTrue(app.buttons["Laser pointer"].waitForExistence(timeout: 5), "The tool is on the bar")
    app.buttons["Laser pointer"].tap()
    drag(canvas, 0.25, 0.3, 0.6, 0.35)
    let predicate = NSPredicate(format: "value == %@", "0 strokes")
    expectation(for: predicate, evaluatedWith: canvas)
    waitForExpectations(timeout: 5) { _ in }
    XCTAssertEqual(canvas.value as? String, "0 strokes", "a laser trail is never ink")
  }

  @MainActor private func keep(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  // The ruler lies over the document while one writes with the pen, and goes with the document.
  @MainActor func testARulerLiesOnThePageAndLeavesWithTheDocument() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    let canvas = openNotebook(app)
    let ruler = app.buttons["rulerButton"]
    XCTAssertTrue(ruler.waitForExistence(timeout: 5), "The ruler is in the bar of the pen")
    XCTAssertTrue(app.buttons["More"].isHittable, "the menu of the document is always there")
    XCTAssertEqual(ruler.value as? String, "Off")
    ruler.tap()
    XCTAssertTrue(app.otherElements["ruler"].waitForExistence(timeout: 5), "the ruler lies on the page")
    let frame = app.otherElements["ruler"].frame
    // Just above its upper edge, and not level: the line is laid on the edge.
    let window = app.windows.firstMatch
    func at(_ x: Double, _ y: Double) -> XCUICoordinate {
      window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
    }
    at(frame.minX + 60, frame.minY - 12).press(
      forDuration: 0.05, thenDragTo: at(frame.maxX - 60, frame.minY - 40))
    expectation(for: NSPredicate(format: "value == %@", "1 strokes"), evaluatedWith: canvas)
    waitForExpectations(timeout: 10)
    keep("ruler-line")
    // A finger on it moves it and writes nothing.
    at(frame.midX, frame.midY).press(forDuration: 0.05, thenDragTo: at(frame.midX + 30, frame.midY + 160))
    XCTAssertGreaterThan(app.otherElements["ruler"].frame.midY, frame.midY + 80, "the finger moves it")
    XCTAssertEqual(canvas.value as? String, "1 strokes")
    keep("ruler-moved")
    app.buttons["Documents"].firstMatch.tap()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 10))
    XCTAssertFalse(app.otherElements["ruler"].exists, "no ruler over the library")
  }
}
