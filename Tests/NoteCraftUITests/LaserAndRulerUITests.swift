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

  @MainActor func testTheRulerIsSwitchedOnAndOffInTheShapesBar() throws {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = ["--ui-test-reset-input"]
    launchWithFreshStorage(app)
    _ = openNotebook(app)
    app.buttons["Shapes"].tap()
    let ruler = app.buttons["rulerButton"]
    XCTAssertTrue(ruler.waitForExistence(timeout: 5), "The ruler is in the Shapes bar")
    XCTAssertEqual(ruler.value as? String, "Off")
    ruler.tap()
    XCTAssertTrue(
      app.buttons["rulerButton"].waitForExistence(timeout: 2))
    let on = NSPredicate(format: "value == %@", "On")
    expectation(for: on, evaluatedWith: app.buttons["rulerButton"])
    waitForExpectations(timeout: 5) { _ in }
    app.buttons["rulerButton"].tap()
    let off = NSPredicate(format: "value == %@", "Off")
    expectation(for: off, evaluatedWith: app.buttons["rulerButton"])
    waitForExpectations(timeout: 5) { _ in }
  }
}
