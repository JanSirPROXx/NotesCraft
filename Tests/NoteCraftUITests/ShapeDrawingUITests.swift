import XCTest

final class ShapeDrawingUITests: XCTestCase {
  @MainActor func testDrawingSquareAndCircleAndChangingSnapSettings() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launchArguments = [
      "--ui-test-reset-input", "--ui-test-storage=ShapeDrawing-\(UUID().uuidString.prefix(8))",
    ]
    app.launch()
    XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 20))
    app.buttons["New"].tap()
    app.buttons["Notebook"].tap()
    XCTAssertTrue(app.buttons["Create"].waitForExistence(timeout: 5))
    app.buttons["Create"].tap()
    let canvas = app.descendants(matching: .any)["drawingCanvas"].firstMatch
    XCTAssertTrue(canvas.waitForExistence(timeout: 10))
    changeSetting(app, "Apple Pencil only")

    app.buttons["Shapes"].tap()
    app.buttons["Shape: Freehand"].tap()
    app.buttons["Square"].tap()
    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
      canvas.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }
    point(0.17, 0.2).press(forDuration: 0.05, thenDragTo: point(0.34, 0.24))
    XCTAssertEqual(canvas.value as? String, "1 strokes")
    app.buttons["Shape: Square"].tap()
    app.buttons["Circle"].tap()
    point(0.55, 0.42).press(forDuration: 0.05, thenDragTo: point(0.72, 0.46))
    XCTAssertEqual(canvas.value as? String, "2 strokes")

    app.buttons["More"].tap()
    app.buttons["Settings"].tap()
    let snap = app.switches["snapShapesSetting"]
    scrollSheet(app, to: snap)
    XCTAssertTrue(snap.isHittable)
    let before = snap.value as? String
    flip(snap)
    XCTAssertNotEqual(snap.value as? String, before)
    app.buttons["Done"].tap()
    XCTAssertEqual(canvas.value as? String, "2 strokes")
  }
}
